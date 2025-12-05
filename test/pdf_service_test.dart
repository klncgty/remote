import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf_to_word/services/pdf_service.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

void main() {
  final service = PdfService();
  late Uint8List samplePdf;

  setUp(() {
    samplePdf = _buildSamplePdf(pageCount: 3);
  });

  test('pdfToJpg renders every page as image', () async {
    final images = await service.pdfToJpg(samplePdf);
    expect(images.length, 3);
    for (final data in images) {
      expect(data.isNotEmpty, true);
    }
  });

  test('imagesToPdf creates a single document', () async {
    final imgBytes = _buildSampleImage();
    final pdf = await service.imagesToPdf([imgBytes, imgBytes]);
    final document = PdfDocument(inputBytes: pdf);
    expect(document.pages.count, 2);
    document.dispose();
  });

  test('mergePdfs combines page counts', () async {
    final second = _buildSamplePdf(pageCount: 2);
    final merged = await service.mergePdfs([samplePdf, second]);
    final doc = PdfDocument(inputBytes: merged);
    expect(doc.pages.count, 5);
    doc.dispose();
  });

  test('splitPdf returns per-page documents', () async {
    final parts = await service.splitPdf(samplePdf);
    expect(parts.length, 3);
    for (final part in parts) {
      final doc = PdfDocument(inputBytes: part);
      expect(doc.pages.count, 1);
      doc.dispose();
    }
  });

  test('encrypt and decrypt roundtrip', () async {
    const password = '12345';
    final encrypted = await service.encryptPdf(samplePdf, password);
    final locked = PdfDocument(inputBytes: encrypted, password: password);
    expect(locked.pages.count, 3);
    locked.dispose();
    final decrypted = await service.decryptPdf(encrypted, password);
    final doc = PdfDocument(inputBytes: decrypted);
    expect(doc.pages.count, 3);
    doc.dispose();
  });

  test('compressPdf reduces or keeps manageable size', () async {
    final compressed = await service.compressPdf(samplePdf, ratio: 0.5);
    expect(compressed.lengthInBytes <= samplePdf.lengthInBytes, true);
  });
}

Uint8List _buildSamplePdf({int pageCount = 1}) {
  final doc = PdfDocument();
  for (int i = 0; i < pageCount; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Sayfa ${i + 1}',
      PdfStandardFont(PdfFontFamily.helvetica, 18),
      bounds: const Rect.fromLTWH(0, 0, 200, 40),
    );
  }
  final bytes = doc.saveSync();
  doc.dispose();
  return Uint8List.fromList(bytes);
}

Uint8List _buildSampleImage({int width = 200, int height = 200}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(255, 0, 0));
  return Uint8List.fromList(img.encodeJpg(image));
}
