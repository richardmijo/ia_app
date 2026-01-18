# Real-time Image Classification App

A robust Flutter application for real-time image classification using TensorFlow Lite.

## Features
- Real-time inference using Camera stream.
- Runs inference in a background Isolate for smooth UI performance.
- Dynamic label loading (agnostic to class names).
- MobileNet/EfficientNet compatible (finetuned via Teachable Machine).

## Getting Started

1.  **Dependencies**:
    Run `flutter pub get` to install dependencies.

2.  **Platform Setup**:
    - **Android**: Ensure `minSdkVersion` is at least 21 in `android/app/build.gradle`.
    - **iOS**: Add camera permissions to `ios/Runner/Info.plist`:
        ```xml
        <key>NSCameraUsageDescription</key>
        <string>This app needs camera access to classify images.</string>
        ```

## Updating the Model

To update the classification model (e.g., sticking with 2 classes or expanding to 10):

1.  **Train/Export**:
    - Train your model in [Google Teachable Machine](https://teachablemachine.withgoogle.com/).
    - Export as **TensorFlow Lite** (Float32 or Quantized).
    - You will get a zip file containing `model.tflite` and `labels.txt`.

2.  **Replace Assets**:
    - Replace `assets/model.tflite` with your new model file.
    - Replace `assets/labels.txt` with your new labels file.

3.  **Hot Restart**:
    - Restart the app. The `ClassifierService` will automatically read the new labels and model on startup. No code changes required!

## Architecture

- `lib/services/classifier_service.dart`: Handles TFLite loading and Isolate wrapping.
- `lib/ui/camera_view.dart`: Manages camera controller and frame streaming.
- `lib/utils/image_utils.dart`: Helpers for YUV conversion.
