import 'dart:ui';
import 'package:flutter/material.dart';
import '../services/classifier_service.dart';
import 'camera_view.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  final ClassifierService _classifier = ClassifierService();

  String _label = "Initializing...";
  double _confidence = 0.0;
  String _lastError = "";

  late AnimationController _scannerController;

  @override
  void initState() {
    super.initState();
    _startClassifier();

    _scannerController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
  }

  Future<void> _startClassifier() async {
    await _classifier.initialize();
    _classifier.results.listen((result) {
      if (!mounted) return;

      if (result['type'] == 'error') {
        setState(() {
          _lastError = result['message'];
        });
        return;
      }

      setState(() {
        _label = result['label'];
        _confidence = result['confidence'];
        _lastError = "";
      });
    });
  }

  @override
  void dispose() {
    _classifier.dispose();
    _scannerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Dark theme for a "Premium" tech feel
    return Theme(
      data: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.black,
        primaryColor: Colors.cyanAccent,
      ),
      child: Scaffold(
        body: Stack(
          children: [
            // 1. Camera Layer
            Positioned.fill(
              child: CameraView(
                onImage: (image) {
                  if (_classifier.isReady) {
                    _classifier.predict(image);
                  }
                },
              ),
            ),

            // 2. Scanner Overlay (Central focus)
            Positioned.fill(
              child: CustomPaint(painter: ScannerPainter(_scannerController)),
            ),

            // 3. Header
            Positioned(
              top: 60,
              left: 0,
              right: 0,
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(30),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      color: Colors.black.withOpacity(0.3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.hub, color: Colors.cyanAccent, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            "NEURAL VISION",
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              letterSpacing: 2.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 4. Error Overlay
            if (_lastError.isNotEmpty)
              Positioned(
                top: 120,
                left: 20,
                right: 20,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.9),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    "SYSTEM ERROR: $_lastError",
                    style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'Courier',
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),

            // 5. Bottom Result Panel (Glassmorphism)
            Positioned(
              bottom: 40,
              left: 20,
              right: 20,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.6),
                      border: Border.all(
                        color: Colors.cyanAccent.withOpacity(0.3),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black45,
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          "DETECTED OBJECT",
                          style: TextStyle(
                            color: Colors.cyanAccent.withOpacity(0.8),
                            fontSize: 10,
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _buildMainLabel(),
                        const SizedBox(height: 16),
                        _buildConfidenceBar(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMainLabel() {
    if (_confidence < 0.3) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.white54),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            "Analyzing scene...",
            style: TextStyle(
              fontSize: 18,
              color: Colors.white54,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Text(
        _label.toUpperCase(),
        key: ValueKey(_label),
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 36,
          fontWeight: FontWeight.w900,
          color: Colors.white,
          letterSpacing: 1.2,
          shadows: [Shadow(color: Colors.cyanAccent, blurRadius: 10)],
        ),
      ),
    );
  }

  Widget _buildConfidenceBar() {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "CONFIDENCE",
              style: TextStyle(
                color: Colors.grey[400],
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              "${(_confidence * 100).toInt()}%",
              style: TextStyle(
                color: _confidence > 0.8 ? Colors.cyanAccent : Colors.orange,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                fontFamily: 'Courier',
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: _confidence,
            backgroundColor: Colors.white10,
            valueColor: AlwaysStoppedAnimation<Color>(
              _confidence > 0.7 ? Colors.cyanAccent : Colors.orangeAccent,
            ),
            minHeight: 6,
          ),
        ),
      ],
    );
  }
}

class ScannerPainter extends CustomPainter {
  final Animation<double> animation;

  ScannerPainter(this.animation) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.cyanAccent.withOpacity(0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final glowPaint = Paint()
      ..color = Colors.cyanAccent.withOpacity(0.2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);

    final double centerSize = 250;
    final Rect centerRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: centerSize,
      height: centerSize,
    );

    // Draw Corner Brackets (Glow first)
    double bracketLen = 20;

    // Top Left
    Path tlPath = Path()
      ..moveTo(centerRect.left, centerRect.top + bracketLen)
      ..lineTo(centerRect.left, centerRect.top)
      ..lineTo(centerRect.left + bracketLen, centerRect.top);
    canvas.drawPath(tlPath, glowPaint);
    canvas.drawPath(tlPath, paint);

    // Top Right
    Path trPath = Path()
      ..moveTo(centerRect.right - bracketLen, centerRect.top)
      ..lineTo(centerRect.right, centerRect.top)
      ..lineTo(centerRect.right, centerRect.top + bracketLen);
    canvas.drawPath(trPath, glowPaint);
    canvas.drawPath(trPath, paint);

    // Bottom Right
    Path brPath = Path()
      ..moveTo(centerRect.right, centerRect.bottom - bracketLen)
      ..lineTo(centerRect.right, centerRect.bottom)
      ..lineTo(centerRect.right - bracketLen, centerRect.bottom);
    canvas.drawPath(brPath, glowPaint);
    canvas.drawPath(brPath, paint);

    // Bottom Left
    Path blPath = Path()
      ..moveTo(centerRect.left + bracketLen, centerRect.bottom)
      ..lineTo(centerRect.left, centerRect.bottom)
      ..lineTo(centerRect.left, centerRect.bottom - bracketLen);
    canvas.drawPath(blPath, glowPaint);
    canvas.drawPath(blPath, paint);

    // Draw Scanning Line
    final double scanY = centerRect.top + (centerRect.height * animation.value);

    final scanLinePaint = Paint()
      ..shader =
          LinearGradient(
            colors: [
              Colors.cyanAccent.withOpacity(0),
              Colors.cyanAccent.withOpacity(0.8),
              Colors.cyanAccent.withOpacity(0),
            ],
          ).createShader(
            Rect.fromLTWH(centerRect.left, scanY, centerRect.width, 2),
          );

    canvas.drawLine(
      Offset(centerRect.left, scanY),
      Offset(centerRect.right, scanY),
      scanLinePaint..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(ScannerPainter oldDelegate) => true;
}
