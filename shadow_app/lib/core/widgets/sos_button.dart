import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// Large pulsing red SOS button.
///
/// Designed to be the single entry point for the SOS workflow. The
/// [onPressed] / [onLongPress] callbacks are wired by the SOS module.
class SOSButton extends StatefulWidget {
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String label;
  final double size;

  const SOSButton({
    super.key,
    this.onPressed,
    this.onLongPress,
    this.label = 'SOS',
    this.size = 136,
  });

  @override
  State<SOSButton> createState() => _SOSButtonState();
}

class _SOSButtonState extends State<SOSButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _pulse = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'SOS emergency button',
      button: true,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          final scale = 1.0 + (0.35 * _pulse.value);
          return SizedBox(
            width: widget.size + widget.size * 0.7,
            height: widget.size + widget.size * 0.7,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Expanding fading halo
                Container(
                  width: widget.size * scale,
                  height: widget.size * scale,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.riskCritical.withValues(alpha: 0.22),
                  ),
                ),
                // Solid button
                Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFFEF4444), AppColors.riskCritical],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.riskCritical.withValues(alpha: 0.45),
                        blurRadius: 28,
                        spreadRadius: 2,
                      ),
                    ],
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.85),
                      width: 3,
                    ),
                  ),
                  child: RawMaterialButton(
                    onPressed: widget.onPressed,
                    onLongPress: widget.onLongPress,
                    shape: const CircleBorder(),
                    fillColor: Colors.transparent,
                    elevation: 0,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.sos,
                          color: Colors.white,
                          size: widget.label.length > 3 ? 30 : 36,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.label,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: widget.label.length > 3 ? 14 : 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  }