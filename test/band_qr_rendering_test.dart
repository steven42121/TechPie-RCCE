import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart' as qr;
import 'package:techpie/services/campus_card_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final length in [70, 144, 213, 2000]) {
    testWidgets('public test PNG has an exact unpadded L-level matrix for $length bytes',
        (tester) async {
      final payload = 'TechPie public QR test, NOT a payment code: '.padRight(length, 'x');
      final code = qr.QrCode.fromData(data: payload, errorCorrectLevel: qr.QrErrorCorrectLevel.L);
      final modules = qr.QrImage(code);
      final step = min(4, 512 ~/ code.moduleCount);
      final edge = code.moduleCount * step;
      final result = await tester.runAsync(() async {
        final png = (await CampusCardService.renderWearablePaymentPng(payload))!;
        final codec = await ui.instantiateImageCodec(png);
        final frame = await codec.getNextFrame();
        final width = frame.image.width;
        final height = frame.image.height;
        final rgba = (await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba))!
            .buffer
            .asUint8List();
        frame.image.dispose();
        codec.dispose();
        final directory = Platform.environment['TECHPIE_QR_PREVIEW_DIR'];
        if (directory != null) {
          final output = File('$directory/public-$length.png');
          await output.parent.create(recursive: true);
          await output.writeAsBytes(png);
        }
        return (png: png, width: width, height: height, rgba: rgba);
      });
      expect(result!.png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(result.width, edge);
      expect(result.height, edge);
      expect(edge, lessThanOrEqualTo(512));
      var invalid = 0;
      for (var y = 0; y < edge; y++) {
        for (var x = 0; x < edge; x++) {
          final index = (y * edge + x) * 4;
          final expected = modules.isDark(y ~/ step, x ~/ step) ? 0 : 255;
          // The installed painter anti-aliases a half-pixel at some diagonal
          // corners. Thresholded pixels and solid module centers must agree.
          final actual = result.rgba[index] < 128 ? 0 : 255;
          final center = x % step == step ~/ 2 && y % step == step ~/ 2;
          if (actual != expected ||
              (center && result.rgba[index] != expected) ||
              result.rgba[index + 1] != result.rgba[index] ||
              result.rgba[index + 2] != result.rgba[index] ||
              result.rgba[index + 3] != 255) {
            invalid++;
          }
        }
      }
      expect(
        invalid,
        0,
        reason: 'The thresholded matrix, solid centers and all edges must match without clipping.',
      );
    });
  }
}
