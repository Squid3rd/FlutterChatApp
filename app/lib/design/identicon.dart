import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'tokens.dart';

/// GitHub-style 5×5 mirrored pixel avatar, generated from the user id.
/// Same id → same pattern and colour everywhere, no uploads needed.
class Identicon extends StatelessWidget {
  const Identicon({super.key, required this.user, this.size = 40, this.showOnline = true});
  final User user;
  final double size;
  final bool showOnline;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final color = context.handleColor(user.id);
    final dot = max(9.0, size * 0.24);
    return Semantics(
      label: user.name,
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: c.panel,
                borderRadius: BorderRadius.circular(size > 48 ? Radii.lg : Radii.md),
                border: Border.all(color: c.line),
              ),
              padding: EdgeInsets.all(size * 0.16),
              child: CustomPaint(painter: _PixelPainter(_bits(user.id), color)),
            ),
            if (showOnline)
              Positioned(
                right: -2,
                bottom: -2,
                child: AnimatedScale(
                  scale: user.online ? 1 : 0,
                  duration: Motion.of(context, Motion.base),
                  curve: Motion.pop,
                  child: Container(
                    width: dot,
                    height: dot,
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(color: c.bg, width: 2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 15 bits → left 3 columns of a 5×5 grid; columns 3–4 mirror 1–0.
  static int _bits(String id) {
    // Small multiplier + masking keeps every intermediate below 2^53, so web (doubles) and
    // native (ints) produce the identical pattern.
    var h = 0x2c9277b5;
    for (final b in id.codeUnits) {
      h = ((h ^ b) * 1103) & 0x3fffffff;
      h ^= h >> 13;
    }
    h = (h * 1103) & 0x3fffffff;
    h ^= h >> 7;
    // Guarantee at least a few lit pixels so nobody gets an empty square.
    return (h & 0x7fff) | 0x0421;
  }
}

/// Avatar for a group: a `#` tile in the group's handle colour.
class GroupIcon extends StatelessWidget {
  const GroupIcon({super.key, required this.id, required this.name, this.size = 40});
  final String id;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Semantics(
      label: name,
      image: true,
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.panel,
            borderRadius: BorderRadius.circular(size > 48 ? Radii.lg : Radii.md),
            border: Border.all(color: c.line),
          ),
          child: Text(
            '#',
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: size * 0.5,
              height: 1,
              fontWeight: FontWeight.w800,
              color: context.handleColor(id),
            ),
          ),
        ),
      ),
    );
  }
}

class _PixelPainter extends CustomPainter {
  _PixelPainter(this.bits, this.color);
  final int bits;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / 5;
    final p = Paint()..color = color;
    for (var col = 0; col < 3; col++) {
      for (var row = 0; row < 5; row++) {
        if (bits & (1 << (col * 5 + row)) == 0) continue;
        for (final x in {col, 4 - col}) {
          canvas.drawRect(Rect.fromLTWH(x * cell, row * cell, cell, cell).deflate(cell * 0.06), p);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PixelPainter old) => old.bits != bits || old.color != color;
}
