// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

QrImage remotePlayQrImage(String text) =>
    QrImage(QrCode(payload: QrPayload.fromString(text)));

class RemotePlayQr extends StatelessWidget {
  const RemotePlayQr({super.key, required this.text, this.size = 220});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = remotePlayQrImage(text);
    final side = image.moduleCount + 8;
    // Even pixels per module, at least eight: the code still scans halved.
    var px = ((size / side).ceil() / 2).ceil() * 2;
    if (px < 8) px = 8;
    final full = (px * side).toDouble();
    return Container(
      key: const Key('remote-play-qr'),
      width: full,
      height: full,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFF3EEFB),
        borderRadius: BorderRadius.circular(14),
      ),
      child: CustomPaint(painter: RemotePlayQrPainter(image, text)),
    );
  }
}

class RemotePlayQrPainter extends CustomPainter {
  RemotePlayQrPainter(this.image, this.text);

  final QrImage image;
  final String text;

  @override
  void paint(Canvas canvas, Size size) {
    final side = image.moduleCount + 8;
    var cell = (size.shortestSide / side).floor();
    if (cell < 1) cell = 1;
    final px = cell.toDouble();
    final dx = (size.width - px * side) / 2;
    final dy = (size.height - px * side) / 2;
    final dark = Paint()..color = const Color(0xFF211A33);
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(dx + (col + 4) * px, dy + (row + 4) * px, px, px),
            dark,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant RemotePlayQrPainter old) => old.text != text;
}
