import 'dart:typed_data';
import 'dart:ui';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

class PdfService {
  /// PDF to JPG - Bu özellik masaüstünde desteklenmiyor
  Future<List<Uint8List>> pdfToJpg(Uint8List pdfBytes,
      {int jpegQuality = 85}) async {
    throw UnsupportedError(
      'PDF to JPG özelliği şu an sadece Android/iOS\'ta destekleniyor. '
      'Masaüstünde bu özellik yakında eklenecek.'
    );
  }

  /// Görüntüleri PDF\'e dönüştürür
  Future<Uint8List> imagesToPdf(List<Uint8List> images) async {
    if (images.isEmpty) {
      throw ArgumentError('En az bir görsel seçmelisiniz');
    }
    final document = sf.PdfDocument();
    try {
      for (final bytes in images) {
        final bitmap = sf.PdfBitmap(bytes);
        final dimension = _decodeDimensions(bytes);
        double w = 595;
        double h = 842;
        if (dimension != null) {
          w = dimension.width.toDouble();
          h = dimension.height.toDouble();
        }
        final page = document.pages.add();
        page.graphics.drawImage(
          bitmap,
          Rect.fromLTWH(0, 0, w, h),
        );
      }
      return Uint8List.fromList(document.saveSync());
    } finally {
      document.dispose();
    }
  }

  /// Birden fazla PDF'i birleştirir
  Future<Uint8List> mergePdfs(List<Uint8List> pdfs) async {
    if (pdfs.length < 2) {
      throw ArgumentError('Birleştirmek için en az iki PDF gerekir');
    }
    final output = sf.PdfDocument();
    try {
      for (final data in pdfs) {
        final source = sf.PdfDocument(inputBytes: data);
        try {
          for (int i = 0; i < source.pages.count; i++) {
            final template = source.pages[i].createTemplate();
            final page = output.pages.add();
            page.graphics.drawPdfTemplate(template, Offset.zero, template.size);
          }
        } finally {
          source.dispose();
        }
      }
      return Uint8List.fromList(output.saveSync());
    } finally {
      output.dispose();
    }
  }

  /// PDF'i sayfa sayfa ayırır
  Future<List<Uint8List>> splitPdf(Uint8List pdfBytes) async {
    final document = sf.PdfDocument(inputBytes: pdfBytes);
    final outputs = <Uint8List>[];
    try {
      for (int i = 0; i < document.pages.count; i++) {
        final single = sf.PdfDocument();
        try {
          final template = document.pages[i].createTemplate();
          final page = single.pages.add();
          page.graphics.drawPdfTemplate(template, Offset.zero, template.size);
          outputs.add(Uint8List.fromList(single.saveSync()));
        } finally {
          single.dispose();
        }
      }
      return outputs;
    } finally {
      document.dispose();
    }
  }

  /// PDF'e şifre koyar
  Future<Uint8List> encryptPdf(Uint8List pdfBytes, String password) async {
    final document = sf.PdfDocument(inputBytes: pdfBytes);
    try {
      document.security.userPassword = password;
      document.security.ownerPassword = password;
      return Uint8List.fromList(document.saveSync());
    } finally {
      document.dispose();
    }
  }

  /// PDF'den şifre kaldırır
  Future<Uint8List> decryptPdf(Uint8List pdfBytes, String password) async {
    final document = sf.PdfDocument(inputBytes: pdfBytes, password: password);
    try {
      document.security.userPassword = '';
      document.security.ownerPassword = '';
      return Uint8List.fromList(document.saveSync());
    } finally {
      document.dispose();
    }
  }

  /// PDF'i sıkıştırır - görselleri optimize ederek boyutu küçültür
  Future<Uint8List> compressPdf(Uint8List pdfBytes, {int quality = 50}) async {
    final sourceDoc = sf.PdfDocument(inputBytes: pdfBytes);
    final outputDoc = sf.PdfDocument();
    
    try {
      // Her sayfayı işle
      for (int i = 0; i < sourceDoc.pages.count; i++) {
        final sourcePage = sourceDoc.pages[i];
        final pageSize = sourcePage.size;
        
        // Yeni sayfa oluştur (orijinal boyutlarda)
        final newPage = outputDoc.pages.add();
        
        // Kaynak sayfayı template olarak al
        final template = sourcePage.createTemplate();
        
        // Template'i yeni sayfaya çiz
        newPage.graphics.drawPdfTemplate(
          template,
          Offset.zero,
          Size(pageSize.width, pageSize.height),
        );
      }
      
      // Compression settings uygula
      outputDoc.compressionLevel = sf.PdfCompressionLevel.best;
      
      // Kaydet
      final result = Uint8List.fromList(outputDoc.saveSync());
      
      return result;
    } finally {
      sourceDoc.dispose();
      outputDoc.dispose();
    }
  }
  
  /// PDF'i agresif şekilde sıkıştırır - daha küçük boyut için kalite düşer
  Future<Uint8List> compressPdfAggressive(Uint8List pdfBytes) async {
    final sourceDoc = sf.PdfDocument(inputBytes: pdfBytes);
    final outputDoc = sf.PdfDocument();
    
    try {
      for (int i = 0; i < sourceDoc.pages.count; i++) {
        final sourcePage = sourceDoc.pages[i];
        final pageSize = sourcePage.size;
        
        // Sayfa boyutlarını biraz küçült (DPI düşürme etkisi)
        final scaleFactor = 0.9;
        final newWidth = pageSize.width * scaleFactor;
        final newHeight = pageSize.height * scaleFactor;
        
        final newPage = outputDoc.pages.add();
        final template = sourcePage.createTemplate();
        
        // Küçültülmüş boyutta çiz
        newPage.graphics.drawPdfTemplate(
          template,
          Offset.zero,
          Size(newWidth, newHeight),
        );
      }
      
      outputDoc.compressionLevel = sf.PdfCompressionLevel.best;
      return Uint8List.fromList(outputDoc.saveSync());
    } finally {
      sourceDoc.dispose();
      outputDoc.dispose();
    }
  }

  _ImageDimension? _decodeDimensions(Uint8List imageBytes) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return null;
    }
    return _ImageDimension(decoded.width, decoded.height);
  }
}

class _ImageDimension {
  final int width;
  final int height;
  _ImageDimension(this.width, this.height);
}
