import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pdf_to_word/services/pdf_service.dart';
import 'package:pdf_to_word/pages/processing_page.dart';
import 'package:pdf_to_word/widgets/banner_ad_widget.dart';
import 'package:share_plus/share_plus.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid || Platform.isIOS) {
    await MobileAds.instance.initialize();
  }
  runApp(const MyApp());
}

const String defaultBackend = "http://localhost:8001/convert";
const String removeAdsProductId = "remove_ads_29tl";

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PDF Tools',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFFF3B30)),
        useMaterial3: false,
      ),
      home: const ConverterPage(),
    );
  }
}

class ConverterPage extends StatefulWidget {
  const ConverterPage({super.key});

  @override
  State<ConverterPage> createState() => _ConverterPageState();
}

class _ConverterPageState extends State<ConverterPage> {
  final PdfService _pdfService = PdfService();
  final ImagePicker _imagePicker = ImagePicker();
  InAppPurchase? _iap;
  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  final List<PlatformFile> _files = [];
  late TextEditingController _backendController;
  bool _isBusy = false;
  String backendUrl = defaultBackend;
  InterstitialAd? _interstitialAd;
  bool _isAdFree = false;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _backendController = TextEditingController(text: backendUrl);
    _initNotifications();
    if (_isMobile) {
      _iap = InAppPurchase.instance;
      _loadInterstitialAd();
      _checkAdFreeStatus();
      _purchaseSub = _iap!.purchaseStream.listen(_onPurchaseUpdated);
    }
  }

  @override
  void dispose() {
    _backendController.dispose();
    _purchaseSub?.cancel();
    super.dispose();
  }

  Future<void> _initNotifications() async {
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    final initSettings = InitializationSettings(android: androidSettings);
    await _notificationsPlugin.initialize(initSettings);
  }

  void _loadInterstitialAd() {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    InterstitialAd.load(
      adUnitId: 'your-admob-unit-id',
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) => _interstitialAd = ad,
        onAdFailedToLoad: (_) => _interstitialAd = null,
      ),
    );
  }

  void _showInterstitialAd() {
    if (_interstitialAd != null && !_isAdFree) {
      _interstitialAd!.show();
      _loadInterstitialAd();
    }
  }

  Future<void> _checkAdFreeStatus() async {
    // TODO: Persist purchase status
  }

  void _onPurchaseUpdated(List<PurchaseDetails> detailsList) {
    for (final purchase in detailsList) {
      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        setState(() => _isAdFree = true);
      }
      if (purchase.pendingCompletePurchase) {
        _iap?.completePurchase(purchase);
      }
    }
  }

  Future<void> _showDownloadNotification(String title, String body) async {
    // Sadece mobilde bildirim göster
    if (!Platform.isAndroid && !Platform.isIOS) return;
    
    try {
      const androidDetails = AndroidNotificationDetails(
        'downloads',
        'Downloads',
        channelDescription: 'İşlem bildirimleri',
        importance: Importance.max,
        priority: Priority.high,
      );
      const notificationDetails = NotificationDetails(android: androidDetails);
      await _notificationsPlugin.show(0, title, body, notificationDetails);
    } catch (e) {
      // Bildirim gösterilemezse sessizce devam et
      debugPrint('Bildirim gösterilemedi: $e');
    }
  }

  Future<Directory> _appDir() async {
    if (Platform.isAndroid) {
      final status = await Permission.manageExternalStorage.request();
      if (status.isGranted) {
        final dir = await getExternalStorageDirectory();
        if (dir != null) return dir;
      }
    }
    return getApplicationDocumentsDirectory();
  }

  Future<void> _performTool(Future<void> Function() task, {String? successMessage, String? outputPath}) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    
    // Loading dialog göster
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Text('Processing...'),
          ],
        ),
      ),
    );
    
    try {
      await task();
      // Loading dialog kapat
      if (mounted) Navigator.of(context).pop();
      _showInterstitialAd();
    } catch (e) {
      // Loading dialog kapat
      if (mounted) Navigator.of(context).pop();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Operation failed: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
      await _showDownloadNotification('Operation failed', e.toString());
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _showSuccessAndOpen(String title, String filePath) async {
    await _showDownloadNotification(title, filePath);
    if (mounted) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 28),
              const SizedBox(width: 10),
              Expanded(child: Text(title)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('File saved successfully:'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: SelectableText(
                  filePath,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: filePath));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Path copied!')),
                );
              },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.of(context).pop();
                await _openFile(filePath);
              },
              icon: const Icon(Icons.folder_open),
              label: const Text('Open File'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _openFile(String filePath) async {
    try {
      if (Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,', filePath]);
      } else if (Platform.isMacOS) {
        await Process.run('open', ['-R', filePath]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [p.dirname(filePath)]);
      } else if (Platform.isAndroid || Platform.isIOS) {
        // Mobilde dosyayı paylaş
        await Share.shareXFiles([XFile(filePath)], text: 'PDF Result');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file: $e')),
        );
      }
    }
  }

  Future<void> _uploadAndDownload() async {
    final selection = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (selection == null || selection.files.isEmpty) return;

    final fileNames = selection.files.map((f) => f.name).toList();
    final filePaths = <String, String>{};
    final fileBytes = <String, Uint8List>{};
    
    for (final file in selection.files) {
      if (file.path != null) {
        filePaths[file.name] = file.path!;
      } else if (file.bytes != null) {
        fileBytes[file.name] = file.bytes!;
      }
    }

    if (!mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProcessingPage(
          title: 'PDF → Word',
          icon: Icons.description_outlined,
          fileNames: fileNames,
          processFunction: (updateProgress) async {
            updateProgress(0.1, 'Uploading to server...');
            
            final uri = Uri.parse(backendUrl);
            final request = http.MultipartRequest('POST', uri);
            
            for (final name in fileNames) {
              if (filePaths.containsKey(name)) {
                request.files.add(await http.MultipartFile.fromPath('files', filePaths[name]!, filename: name));
              } else if (fileBytes.containsKey(name)) {
                request.files.add(http.MultipartFile.fromBytes('files', fileBytes[name]!, filename: name));
              }
            }

            updateProgress(0.3, 'Converting...');
            
            final response = await request.send();
            final respBody = await response.stream.bytesToString();
            
            if (response.statusCode != 200) {
              throw HttpException('Sunucudan ${response.statusCode} kodu döndü');
            }

            updateProgress(0.6, 'Downloading files...');
            
            final jsonResp = jsonDecode(respBody) as Map<String, dynamic>;
            final downloadUrls = (jsonResp['files'] as List<dynamic>).cast<String>();
            
            if (downloadUrls.isEmpty) {
              throw Exception('No converted files found');
            }

            final dir = await _appDir();
            final results = <ProcessingResult>[];
            final baseUrl = backendUrl.replaceAll('/convert', '');
            
            for (int i = 0; i < downloadUrls.length; i++) {
              updateProgress(0.6 + (0.4 * (i + 1) / downloadUrls.length), 
                'Downloading: ${i + 1}/${downloadUrls.length}');
              
              final downloadPath = downloadUrls[i];
              final downloadUrl = '$baseUrl$downloadPath';
              
              try {
                final docxResponse = await http.get(Uri.parse(downloadUrl));
                if (docxResponse.statusCode == 200) {
                  final fileName = downloadPath.split('/').last;
                  final outPath = p.join(dir.path, fileName);
                  final outFile = File(outPath);
                  await outFile.create(recursive: true);
                  await outFile.writeAsBytes(docxResponse.bodyBytes);
                  
                  results.add(ProcessingResult(
                    originalName: fileNames[i < fileNames.length ? i : 0],
                    processedPath: outPath,
                  ));
                }
              } catch (e) {
                results.add(ProcessingResult(
                  originalName: fileNames[i < fileNames.length ? i : 0],
                  processedPath: '',
                  success: false,
                  error: e.toString(),
                ));
              }
            }
            
            return results;
          },
        ),
      ),
    );
  }

  Future<void> _pickPdfFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (result != null) {
      setState(() {
        _files
          ..clear()
          ..addAll(result.files);
      });
    }
  }

  Future<void> _convertJpgToPdf() async {
    List<String> imageNames = [];
    List<Uint8List> buffers = [];
    
    final pickedImages = await _imagePicker.pickMultiImage();
    if (pickedImages != null && pickedImages.isNotEmpty) {
      for (final image in pickedImages) {
        imageNames.add(image.name);
        buffers.add(await image.readAsBytes());
      }
    } else {
      final fallback = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.image,
        withData: true,
      );
      if (fallback == null || fallback.files.isEmpty) {
        return;
      }
      for (final file in fallback.files) {
        imageNames.add(file.name);
        buffers.add(await _readPlatformFile(file));
      }
    }

    if (!mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProcessingPage(
          title: 'JPG → PDF',
          icon: Icons.photo_library_outlined,
          fileNames: imageNames,
          processFunction: (updateProgress) async {
            updateProgress(0.2, 'Reading images...');
            
            updateProgress(0.5, 'Creating PDF...');
            final pdfBytes = await _pdfService.imagesToPdf(buffers);
            
            updateProgress(0.8, 'Saving...');
            final dir = await _appDir();
            final fileName = _timestampedName('jpg_to_pdf', 'pdf');
            final path = p.join(dir.path, fileName);
            final file = File(path);
            await file.create(recursive: true);
            await file.writeAsBytes(pdfBytes);
            
            updateProgress(1.0, 'Completed!');
            
            return [
              ProcessingResult(
                originalName: '${imageNames.length} images',
                processedPath: path,
              ),
            ];
          },
        ),
      ),
    );
  }

  Future<void> _mergePdfs() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (result == null || result.files.length < 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select at least 2 PDFs')),
        );
      }
      return;
    }

    final fileNames = result.files.map((f) => f.name).toList();
    final fileData = <Uint8List>[];
    for (final file in result.files) {
      fileData.add(await _readPlatformFile(file));
    }

    if (!mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProcessingPage(
          title: 'Merge PDFs',
          icon: Icons.merge_type,
          fileNames: fileNames,
          processFunction: (updateProgress) async {
            updateProgress(0.2, 'Reading PDFs...');
            
            updateProgress(0.5, 'Merging...');
            final merged = await _pdfService.mergePdfs(fileData);
            
            updateProgress(0.8, 'Saving...');
            final dir = await _appDir();
            final fileName = _timestampedName('merged', 'pdf');
            final path = p.join(dir.path, fileName);
            final file = File(path);
            await file.create(recursive: true);
            await file.writeAsBytes(merged);
            
            updateProgress(1.0, 'Completed!');
            
            return [
              ProcessingResult(
                originalName: '${fileNames.length} PDFs merged',
                processedPath: path,
              ),
            ];
          },
        ),
      ),
    );
  }

  Future<void> _splitPdf() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final fileName = result.files.first.name;
    final fileBytes = await _readPlatformFile(result.files.first);

    if (!mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProcessingPage(
          title: 'Split PDF',
          icon: Icons.call_split,
          fileNames: [fileName],
          processFunction: (updateProgress) async {
            updateProgress(0.2, 'Reading PDF...');
            
            updateProgress(0.4, 'Splitting pages...');
            final parts = await _pdfService.splitPdf(fileBytes);
            
            updateProgress(0.6, 'Creating files...');
            final dir = await _appDir();
            final results = <ProcessingResult>[];
            
            for (int i = 0; i < parts.length; i++) {
              updateProgress(0.6 + (0.4 * (i + 1) / parts.length), 
                'Saving page ${i + 1}/${parts.length}...');
              
              final partFileName = '${p.basenameWithoutExtension(fileName)}_page_${i + 1}.pdf';
              final path = p.join(dir.path, partFileName);
              final file = File(path);
              await file.create(recursive: true);
              await file.writeAsBytes(parts[i]);
              
              results.add(ProcessingResult(
                originalName: 'Page ${i + 1}',
                processedPath: path,
              ));
            }
            
            return results;
          },
        ),
      ),
    );
  }

  Future<void> _encryptDecryptPdf() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final action = await _promptPasswordAction();
    if (action == null) return;

    final fileName = result.files.first.name;
    final fileBytes = await _readPlatformFile(result.files.first);
    final isDecrypt = action.removePassword;
    final password = action.password;

    if (!mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProcessingPage(
          title: isDecrypt ? 'Decrypt' : 'Encrypt',
          icon: isDecrypt ? Icons.lock_open : Icons.lock_outline,
          fileNames: [fileName],
          processFunction: (updateProgress) async {
            updateProgress(0.2, 'Reading PDF...');
            
            updateProgress(0.5, isDecrypt ? 'Removing password...' : 'Encrypting...');
            Uint8List output;
            if (isDecrypt) {
              output = await _pdfService.decryptPdf(fileBytes, password);
            } else {
              output = await _pdfService.encryptPdf(fileBytes, password);
            }
            
            updateProgress(0.8, 'Saving...');
            final dir = await _appDir();
            final suffix = isDecrypt ? 'unlocked' : 'locked';
            final outFileName = _timestampedName('pdf_$suffix', 'pdf');
            final path = p.join(dir.path, outFileName);
            final file = File(path);
            await file.create(recursive: true);
            await file.writeAsBytes(output);
            
            updateProgress(1.0, 'Completed!');
            
            return [
              ProcessingResult(
                originalName: fileName,
                processedPath: path,
              ),
            ];
          },
        ),
      ),
    );
  }

  Future<void> _compressPdf() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final fileName = result.files.first.name;
    final fileBytes = await _readPlatformFile(result.files.first);

    if (!mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProcessingPage(
          title: 'Compress',
          icon: Icons.compress,
          fileNames: [fileName],
          processFunction: (updateProgress) async {
            updateProgress(0.1, 'Reading PDF...');
            final originalSize = fileBytes.length;
            
            updateProgress(0.3, 'Analyzing PDF...');
            await Future.delayed(const Duration(milliseconds: 200));
            
            updateProgress(0.5, 'Compressing...');
            final compressed = await _pdfService.compressPdf(fileBytes, quality: 50);
            
            updateProgress(0.7, 'Optimizing...');
            await Future.delayed(const Duration(milliseconds: 100));
            
            updateProgress(0.9, 'Saving...');
            final dir = await _appDir();
            final outFileName = _timestampedName('compressed', 'pdf');
            final path = p.join(dir.path, outFileName);
            final file = File(path);
            await file.create(recursive: true);
            await file.writeAsBytes(compressed);
            
            final originalSizeKb = (originalSize / 1024).toStringAsFixed(1);
            final compressedSizeKb = (compressed.length / 1024).toStringAsFixed(1);
            final savings = ((1 - compressed.length / originalSize) * 100).toStringAsFixed(1);
            
            updateProgress(1.0, 'Completed!');
            
            return [
              ProcessingResult(
                originalName: '$fileName\n$originalSizeKb KB → $compressedSizeKb KB ($savings% saved)',
                processedPath: path,
              ),
            ];
          },
        ),
      ),
    );
  }

  Future<_PasswordAction?> _promptPasswordAction() async {
    final controller = TextEditingController();
    bool removePassword = false;
    return showDialog<_PasswordAction>(
      context: context,
      builder: (context) {
        return StatefulBuilder(builder: (context, setStateDialog) {
          return AlertDialog(
            title: const Text('Password Settings'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Remove password'),
                  value: removePassword,
                  onChanged: (value) => setStateDialog(() => removePassword = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  final password = controller.text.trim();
                  if (password.isEmpty) return;
                  Navigator.of(context).pop(
                    _PasswordAction(removePassword: removePassword, password: password),
                  );
                },
                child: const Text('Apply'),
              ),
            ],
          );
        });
      },
    );
  }

  Future<String> _saveBytes(Uint8List bytes, String fileName) async {
    final dir = await _appDir();
    final path = p.join(dir.path, fileName);
    final file = File(path);
    await file.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return path;
  }

  Future<String> _saveArchive(Archive archive, String prefix) async {
    final encoder = ZipEncoder();
    final data = encoder.encode(archive);
    if (data == null || data.isEmpty) {
      throw Exception('Could not create ZIP');
    }
    return _saveBytes(Uint8List.fromList(data), _timestampedName(prefix, 'zip'));
  }

  String _timestampedName(String prefix, String extension) {
    final millis = DateTime.now().millisecondsSinceEpoch;
    return '${prefix}_$millis.$extension';
  }

  Future<Uint8List> _readPlatformFile(PlatformFile file) async {
    if (file.bytes != null && file.bytes!.isNotEmpty) {
      return file.bytes!;
    }
    if (file.path != null) {
      return File(file.path!).readAsBytes();
    }
    throw Exception('Could not read file: ${file.name}');
  }

  Future<void> _startPurchaseFlow() async {
    if (!_isMobile || _iap == null) {
      await _showDownloadNotification('Info', 'Purchase only available on mobile');
      return;
    }
    final available = await _iap!.isAvailable();
    if (!available) {
      await _showDownloadNotification('Error', 'Store not available');
      return;
    }
    final response = await _iap!.queryProductDetails({removeAdsProductId});
    if (response.productDetails.isEmpty) {
      await _showDownloadNotification('Error', 'Product not found');
      return;
    }
    final purchaseParam = PurchaseParam(productDetails: response.productDetails.first);
    _iap!.buyNonConsumable(purchaseParam: purchaseParam);
  }

  Widget _buildFileList() {
    if (_files.isEmpty) {
      return const Text('No files selected');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _files
          .map((f) => ListTile(
                leading: const Icon(Icons.picture_as_pdf),
                title: Text(f.name),
                subtitle: Text('${(f.size / 1024).toStringAsFixed(1)} KB'),
              ))
          .toList(),
    );
  }

  Widget _buildToolsGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 600;
        final crossAxisCount = isWide ? 3 : 2;
        return GridView.count(
          crossAxisCount: crossAxisCount,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: isWide ? 1.3 : 1.0,
          children: [
            _buildCard('PDF to Word', Icons.description_outlined, _uploadAndDownload),
            _buildCard('JPG to PDF', Icons.photo_library_outlined, _convertJpgToPdf),
            _buildCard('Merge', Icons.merge_type, _mergePdfs),
            _buildCard('Split', Icons.call_split, _splitPdf),
            _buildCard('Encrypt', Icons.lock_outline, _encryptDecryptPdf),
            _buildCard('Compress', Icons.compress, _compressPdf),
          ],
        );
      },
    );
  }

  Widget _buildCard(String title, IconData icon, Future<void> Function() action) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: const Color(0xFFFF3B30),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _isBusy ? null : () => action(),
        child: Container(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 32, color: Colors.white),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('PDF Tools'),
        backgroundColor: const Color(0xFFFF3B30),
        actions: [
          TextButton(
            onPressed: _startPurchaseFlow,
            child: const Text('Go Premium', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildToolsGrid(),
                            const SizedBox(height: 20),
                            // Selected files
                            if (_files.isNotEmpty) ...[
                              const Text(
                                'Selected Files',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 8),
                              _buildFileList(),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Banner Ad at bottom (only shown on mobile)
            if (!_isAdFree) const BannerAdWidget(),
          ],
        ),
      ),
    );
  }
}

class _PasswordAction {
  final bool removePassword;
  final String password;
  _PasswordAction({required this.removePassword, required this.password});
}
