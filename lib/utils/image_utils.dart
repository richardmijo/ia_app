import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;

/// Utils for processing images
class ImageUtils {
  /// Converts a [CameraImage] in YUV420 format to [img.Image] in RGB format
  static img.Image? convertYUV420ToImage(CameraImage cameraImage) {
    final int width = cameraImage.width;
    final int height = cameraImage.height;

    final int uvRowStride = cameraImage.planes[1].bytesPerRow;
    final int? uvPixelStride = cameraImage.planes[1].bytesPerPixel;

    final img.Image image = img.Image(width: width, height: height);

    for (int w = 0; w < width; w++) {
      for (int h = 0; h < height; h++) {
        final int uvIndex =
            uvPixelStride! * (w / 2).floor() + uvRowStride * (h / 2).floor();
        final int index = h * width + w;

        final y = cameraImage.planes[0].bytes[index];
        final u = cameraImage.planes[1].bytes[uvIndex];
        final v = cameraImage.planes[2].bytes[uvIndex];

        image.setPixelRgb(
          w,
          h,
          y.toInt(),
          u.toInt(),
          v.toInt(),
        ); // Placeholder conversion, valid YUV to RGB math needed relative to image package version

        // Proper YUV conversion manually is complex and slow in Dart.
        // Ideally we use a native library or the `image` package's specific YUV support if available.
        // For this demo, let's use a standard approximation or rely on the fact that tflite_flutter
        // helper might have Utils.

        // Actually, for performance, we should do this in the Isolate or C++.
        // But requested is a `utils` folder helper.
        // Let's implement a standard YUV to RGB conversion.

        int r = (y + (1.370705 * (v - 128))).toInt();
        int g = (y - (0.337633 * (u - 128)) - (0.698001 * (v - 128))).toInt();
        int b = (y + (1.732446 * (u - 128))).toInt();

        r = r.clamp(0, 255);
        g = g.clamp(0, 255);
        b = b.clamp(0, 255);

        image.setPixelRgb(w, h, r, g, b);
      }
    }
    return image;
  }

  /// Converts BGRA8888 (iOS) to generic RGB image
  static img.Image convertBGRA8888ToImage(CameraImage cameraImage) {
    return img.Image.fromBytes(
      width: cameraImage.width,
      height: cameraImage.height,
      bytes: cameraImage.planes[0].bytes.buffer,
      order: img.ChannelOrder.bgra,
    );
  }
}
