import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

class ClassifierService {
  Isolate? _isolate;
  SendPort? _sendPort;
  final ReceivePort _receivePort = ReceivePort();

  bool _isReady = false;
  List<String> _labels = [];

  List<String> get labels => _labels;
  bool get isReady => _isReady;

  final StreamController<Map<String, dynamic>> _resultController =
      StreamController.broadcast();
  Stream<Map<String, dynamic>> get results => _resultController.stream;

  Future<void> initialize() async {
    // Load labels first
    final labelsData = await rootBundle.loadString('assets/labels.txt');
    _labels = labelsData.split('\n').where((l) => l.isNotEmpty).toList();

    // Spawn Isolate
    final token = RootIsolateToken.instance!;
    _isolate = await Isolate.spawn(_entryPoint, [_receivePort.sendPort, token]);

    // Handshake
    final completer = Completer<SendPort>();
    _receivePort.listen((message) {
      if (message is SendPort) {
        completer.complete(message);
      } else if (message is Map<String, dynamic>) {
        _resultController.add(message);
      }
    });

    _sendPort = await completer.future;

    // Load model bytes
    final modelData = await rootBundle.load('assets/model.tflite');
    final modelBytes = modelData.buffer.asUint8List();

    _sendPort!.send({
      'type': 'init',
      'modelBytes': modelBytes,
      'labels': _labels,
    });

    _isReady = true;
  }

  void predict(CameraImage cameraImage) {
    if (!_isReady || _sendPort == null) return;

    // We cannot send CameraImage directly (contains pointers). We send bytes + metadata.
    // Concatenate planes for transport
    final bytesList = cameraImage.planes.map((plane) => plane.bytes).toList();

    _sendPort!.send({
      'type': 'predict',
      'planes': bytesList,
      'height': cameraImage.height,
      'width': cameraImage.width,
      // 'yRowStride': cameraImage.planes[0].bytesPerRow, // Removed as unused in isolate
      'uvRowStride': cameraImage.planes[1].bytesPerRow,
      'uvPixelStride': cameraImage.planes[1].bytesPerPixel,
    });
  }

  void dispose() {
    _isolate?.kill();
    _resultController.close();
  }

  // --- Optimized Isolate Entry Point ---
  static void _entryPoint(List<dynamic> args) async {
    final SendPort mainSendPort = args[0] as SendPort;

    final ReceivePort isolateReceivePort = ReceivePort();
    mainSendPort.send(isolateReceivePort.sendPort);

    Interpreter? interpreter;
    List<String> labels = [];
    Tensor? inputTensor;
    Tensor? outputTensor;

    // Moving average for confidence smoothing
    // Map<String, double> smoothedScores = {}; // Simple implementation: just smooth the top result

    // Wait for messages
    await for (final message in isolateReceivePort) {
      if (message is Map<String, dynamic>) {
        final type = message['type'];

        if (type == 'init') {
          final modelBytes = message['modelBytes'] as Uint8List;
          labels = message['labels'] as List<String>;

          try {
            // Configure options for performance
            final options = InterpreterOptions();
            options.threads = 3; // Use multiple threads

            interpreter = Interpreter.fromBuffer(modelBytes, options: options);

            inputTensor = interpreter.getInputTensors().first;
            outputTensor = interpreter.getOutputTensors().first;

            print(
              "Isolate: Optimized Model loaded. Threads: 3. Input: ${inputTensor.shape} Output: ${outputTensor.shape}",
            );

            // Warmup run
            // interpreter.run(...)
          } catch (e) {
            print("Error loading model in Isolate: $e");
            mainSendPort.send({
              'type': 'error',
              'message': "Model load failed: $e",
            });
          }
        } else if (type == 'predict') {
          if (interpreter == null) continue;

          final planes = (message['planes'] as List).cast<Uint8List>();
          final width = message['width'] as int;
          final height = message['height'] as int;
          final uvRowStride = message['uvRowStride'] as int;
          final uvPixelStride = message['uvPixelStride'] as int;

          // --- OPTIMIZATION START: CROP FIRST APPROACH ---

          // We want a 224x224 input for the model.
          // Instead of converting the *entire* 1280x720 image to RGB, then rotating, then resizing...
          // We will find the center 224x224 (mapped to the camera coordinates) and only convert THAT.

          // The camera image is usually 1280x720 (Landscape) or similar.
          // But displayed in Portrait mode on phone.
          // The center of the screen corresponds to the center of the camera frame.

          // Target model size
          const int TARGET_SIZE = 224;

          // The camera sensor is "Landscape" relative to natural device orientation (Portrait).
          // We need to rotate 90 degrees.
          // This means:
          // Display Top    -> Camera Left
          // Display Bottom -> Camera Right
          // Display Left   -> Camera Top
          // Display Right  -> Camera Bottom

          // To get a 224x224 crop from the CENTER of the rotated image:
          // It corresponds to a 224x224 crop from the CENTER of the original sensor image.
          // (Since rotation happens around the center).

          // Actually, we want to crop a square from the source that *covers* the target 224x224 area.
          // For simplicity and speed: We will "Crop and Resize" simultaneously by point sampling.
          // BUT, nearest neighbor on high res is noisy.
          // Better approach:
          // 1. Crop a square region from the center of YUV that is the smallest dimension (e.g. 720x720 from 1280x720).
          // 2. Resize that 720x720 virtual patch to 224x224.

          // Let's implement a direct "Nearest Neighbor" sample from the center square for maximum speed.
          // Source: 1280 x 720. Center crop square: 720x720.
          // Target: 224x224.

          final int cropSize = (width < height) ? width : height; // e.g. 720
          final int startX = (width - cropSize) ~/ 2; // (1280-720)/2 = 280
          final int startY = (height - cropSize) ~/ 2; // (720-720)/2 = 0

          // We need to generate a 224x224 RGB buffer.
          // IMPORTANT: The model likely expects rotated input if we want "Up" to be "Up" in the image.
          // If we just crop center, it's sideways.
          // We need to sample pixels such that the result is rotated.

          Object input;
          final isFloat = (inputTensor!.type == TensorType.float32);

          // Rotated coordinates logic:
          // Target (x,y) in 224x224 (Portrait)
          // Maps to source (sx, sy)
          // 0,0 (Top-Left Portrait) ->
          // In sensor (Landscape) this is Top-Right (if rotated 90 CW) or Buttom-Left (90 CCW).
          // Android sensor usually mounted 90 degrees.
          // Let's assume standard rotation:
          // dest(x, y) = src( center + y_offset, center - x_offset ) ... roughly

          // Let's stick to standard "Crop Center Square" -> "Resize" -> "Rotate" logic but combined.
          // Easier mental model:
          // 1. We want pixel (destX, destY) for the 224x224 buffer.
          // 2. Map (destX, destY) back to source YUV coordinates.

          // Transform:
          // destX (0..223) corresponds to Source Y (because of 90 deg rotation)
          // destY (0..223) corresponds to Source X (inverted?)

          // Let's assume standard back camera: 90 degrees rotation.
          // Dest (0,0) [Top-Left] -> Source [Top-Right] ??
          // Let's try simple center crop WITHOUT rotation first to see orientation?
          // No, models are trained on upright images. Sideways = bad detection.

          // Code for 90 degree rotation (standard Android back camera):
          // new_x = y
          // new_y = height - 1 - x
          // But we are sampling FROM source.
          // So source_x = dest_y
          // source_y = cropSize - 1 - dest_x (if we cropped a square)

          // Let's fill the input buffer directly.

          if (isFloat) {
            Float32List inputBytes = Float32List(
              1 * TARGET_SIZE * TARGET_SIZE * 3,
            );
            int pixelIndex = 0;

            // We iterate over the TARGET 224x224 image
            for (int r = 0; r < TARGET_SIZE; r++) {
              // rows (y)
              for (int c = 0; c < TARGET_SIZE; c++) {
                // cols (x)

                // Map to Source coordinates (Nearest Neighbor)
                // We are mapping 0..223 to 0..719 (conceptually, within the crop)

                // For 90 degree rotation:
                // The "column" c in target corresponds to "row" in source crop
                // The "row" r in target corresponds to "column" in source crop (maybe inverted)

                // Verified generic 90 deg rotation:
                // dest[r, c] = src[c, size - 1 - r] ? No, that's -90.
                // Let's try: dest[r, c] = src[src_r, src_c]

                // Mapping directly to global 1280x720 image:
                // We want to sample from the "Center Square" of the source.
                // Crop dimensions: cropSize x cropSize (720x720)
                // Center of source: (width/2, height/2)

                // Scaled lookup:
                // We need to step 'stepSize' source pixels for every 1 target pixel.
                double step = cropSize / TARGET_SIZE;

                // If we rotate 90 degrees clockwise (Sensor -> Device)
                // Device Top-Left (0,0) is Sensor Top-Right.
                // Device Top-Right (224, 0) is Sensor Bottom-Right.
                // This is confusing.
                // Let's just do:
                // 1. Calculate source 'x' and 'y' for the current crop
                // 2. Rotate them if needed?
                // Actually, let's keep it simple:
                // Just cropping the center 224x224 from the 1280x720 image is "zooming in".
                // Cropping 720x720 and resizing to 224x224 is "full frame square".

                // Let's implement "Full Frame Center Crop" + "90 Deg Rotation".
                // i.e. We take the 720x720 center square.
                // And we read it as if it's rotated.

                // Coordinate mapping for 90 deg rotation:
                // source_x (in crop) = r * step
                // source_y (in crop) = (TARGET_SIZE - 1 - c) * step
                // Let's verify:
                // r=0, c=0 (Top-left) -> sx=0, sy=720 (Bottom-Left of crop). Hmmm.

                // Let's use the 'image' library logic conceptually.
                // rotate 90:
                // p(x,y) = p_old(y, h-1-x)
                // Here:
                // source_x_in_crop = (r * step).toInt()
                // source_y_in_crop = ( (TARGET_SIZE - 1 - c) * step ).toInt()

                // Add offsets to get to absolute source coordinates:
                // The 'y' logic above was: sy = (TARGET - c).
                // Let's correct for standard sensor orientation.
                // Usually sensor x is horizontal, y is vertical.
                // We want to walk the sensor Y for our X, and sensor X for our Y...

                // Let's just USE THE IMAGE LIB for the resize/rotate part for safety on the first pass?
                // No, that was the bottleneck.
                // Let's try a standard mapping.

                // Mapping:
                int sx =
                    startX +
                    (r * step)
                        .toInt(); // Walking Width (Source X) -> Target Y (Rows)
                int sy =
                    startY +
                    ((TARGET_SIZE - 1 - c) * step)
                        .toInt(); // Source Y -> Target X (Cols) reversed

                // Wait, width is 1280 (x), height is 720 (y).
                // We want to rotate.
                // The 'rows' of the target (vertical) should align with 'cols' of source (horizontal 1280).
                // The 'cols' of the target (horizontal) should align with 'rows' of source (vertical 720).

                // So:
                // Target r (0..223) varies Source X.
                // Target c (0..223) varies Source Y.

                // Correct mapping for 90 deg:
                // src_x = startX + r * step
                // src_y = startY + (TARGET_SIZE - 1 - c) * step  <-- this flips the axis

                // Let's safeguard bounds
                sx = sx.clamp(0, width - 1);
                sy = sy.clamp(0, height - 1);

                final int uvIndex =
                    uvPixelStride * (sx / 2).floor() +
                    uvRowStride * (sy / 2).floor();
                final int yIndex = sy * width + sx;

                // YUV to RGB
                final yp = planes[0][yIndex];
                final up = planes[1][uvIndex];
                final vp = planes[2][uvIndex];

                int r_val = (yp + (1.370705 * (vp - 128))).toInt();
                int g_val =
                    (yp - (0.337633 * (up - 128)) - (0.698001 * (vp - 128)))
                        .toInt();
                int b_val = (yp + (1.732446 * (up - 128))).toInt();

                // Normalize -1..1 or 0..1 depending on model.
                // Usually tflite object detection models (MobileNet) expect -1..1 or 0..255 uint8.
                // The original code was using (pixel - 127.5) / 127.5. Let's stick to that.

                inputBytes[pixelIndex++] =
                    (r_val.clamp(0, 255) - 127.5) / 127.5;
                inputBytes[pixelIndex++] =
                    (g_val.clamp(0, 255) - 127.5) / 127.5;
                inputBytes[pixelIndex++] =
                    (b_val.clamp(0, 255) - 127.5) / 127.5;
              }
            }
            input = inputBytes.reshape([1, TARGET_SIZE, TARGET_SIZE, 3]);
          } else {
            // Uint8 Implementation
            Uint8List inputBytes = Uint8List(1 * TARGET_SIZE * TARGET_SIZE * 3);
            int pixelIndex = 0;
            double step = cropSize / TARGET_SIZE;

            for (int r = 0; r < TARGET_SIZE; r++) {
              for (int c = 0; c < TARGET_SIZE; c++) {
                int sx = startX + (r * step).toInt();
                int sy = startY + ((TARGET_SIZE - 1 - c) * step).toInt();

                sx = sx.clamp(0, width - 1);
                sy = sy.clamp(0, height - 1);

                final int uvIndex =
                    uvPixelStride * (sx / 2).floor() +
                    uvRowStride * (sy / 2).floor();
                final int yIndex = sy * width + sx;

                final yp = planes[0][yIndex];
                final up = planes[1][uvIndex];
                final vp = planes[2][uvIndex];

                int r_val = (yp + (1.370705 * (vp - 128))).toInt();
                int g_val =
                    (yp - (0.337633 * (up - 128)) - (0.698001 * (vp - 128)))
                        .toInt();
                int b_val = (yp + (1.732446 * (up - 128))).toInt();

                inputBytes[pixelIndex++] = r_val.clamp(0, 255);
                inputBytes[pixelIndex++] = g_val.clamp(0, 255);
                inputBytes[pixelIndex++] = b_val.clamp(0, 255);
              }
            }
            input = inputBytes.reshape([1, TARGET_SIZE, TARGET_SIZE, 3]);
          }

          // 4. Run Inference
          final outputShape = outputTensor!.shape;
          final outputType = outputTensor.type;

          Object outputBuffer;
          if (outputType == TensorType.float32) {
            outputBuffer = Float32List(
              outputShape.reduce((a, b) => a * b),
            ).reshape(outputShape);
          } else {
            outputBuffer = Uint8List(
              outputShape.reduce((a, b) => a * b),
            ).reshape(outputShape);
          }

          try {
            interpreter.run(input, outputBuffer);
          } catch (e) {
            print("Error running inference: $e");
            mainSendPort.send({'type': 'error', 'message': e.toString()});
            continue;
          }

          // 5. Process Output
          final firstOutput = (outputBuffer as List)[0] as List;

          double maxScore = -1;
          int maxIndex = -1;

          for (int i = 0; i < firstOutput.length; i++) {
            double score = (firstOutput[i] is double)
                ? firstOutput[i]
                : (firstOutput[i] as int).toDouble();
            if (outputType == TensorType.uint8) score /= 255.0;

            if (score > maxScore) {
              maxScore = score;
              maxIndex = i;
            }
          }

          String label = "Scanning..."; // Default if low confidence
          if (maxIndex != -1 && maxIndex < labels.length) {
            // Only show if confidence is decent, else "Unknown" or keep previous?
            // Let's just send the raw best guess.
            final rawLabel = labels[maxIndex];
            label = rawLabel.replaceAll(
              RegExp(r'^\d+\s*'),
              '',
            ); // Clean "0 label"
          }

          mainSendPort.send({
            'label': label,
            'confidence': maxScore,
            'index': maxIndex,
          });
        }
      }
    }
  }
}
