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
    return Container(
      key: const Key('remote-play-qr'),
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFF3EEFB),
        borderRadius: BorderRadius.circular(14),
      ),
      child: CustomPaint(painter: RemotePlayQrPainter(remotePlayQrImage(text))),
    );
  }
}

class RemotePlayQrPainter extends CustomPainter {
  RemotePlayQrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final side = image.moduleCount + 8;
    final cell = size.shortestSide / side;
    final dark = Paint()..color = const Color(0xFF211A33);
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH((col + 4) * cell, (row + 4) * cell, cell, cell),
            dark,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant RemotePlayQrPainter old) =>
      old.image.moduleCount != image.moduleCount;
}
