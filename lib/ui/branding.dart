import 'package:flutter/material.dart';
import 'theme.dart';

/// Renders the supplied YapSafe logo. The asset was not present in the
/// repository when this build was produced, so a clean wordmark fallback is used
/// rather than a fabricated substitute image. Drop the real file at
/// `assets/branding/yapsafe_logo.jpg` and it will be used automatically.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 96, this.showWordmark = true});
  final double size;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipOval(
          child: SizedBox(
            width: size,
            height: size,
            child: Image.asset(
              'assets/branding/yapsafe_logo.jpg',
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => _fallback(context, yc),
            ),
          ),
        ),
        if (showWordmark) ...[
          const SizedBox(height: 10),
          Text('YapSafe',
              style: TextStyle(
                  fontSize: size * 0.26,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: yc.text)),
        ],
      ],
    );
  }

  Widget _fallback(BuildContext context, YColor yc) {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: yc.elevated,
        border: Border.all(color: yc.primary.withValues(alpha: 0.6), width: 2),
        boxShadow: [
          BoxShadow(
            color: yc.primary.withValues(alpha: 0.20),
            blurRadius: size * 0.35,
            spreadRadius: size * 0.04,
          ),
        ],
      ),
      child: Icon(Icons.lock_outline,
          size: size * 0.46, color: yc.primary),
    );
  }
}

/// Compact brand mark for the sidebar header.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28});
  final double size;
  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image.asset(
          'assets/branding/yapsafe_logo.jpg',
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: yc.elevated,
              border: Border.all(color: yc.primary.withValues(alpha: 0.6)),
            ),
            child: Icon(Icons.lock_outline, size: size * 0.55, color: yc.primary),
          ),
        ),
      ),
    );
  }
}
