import 'dart:convert';
import 'dart:io' show Directory, File, Platform, Process;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'otp_service.dart';

class AutoRunConfig {
  final String saveFolder;
  final String eventLabel;
  final bool startFromCurrent;
  final bool autoSwitchServer;
  final bool autoSubmit;
  final int maxRetriesPerPerson;
  final List<OtpServiceItem> serverQueue;
  final int initialBalance;
  final int concurrency;

  const AutoRunConfig({
    required this.saveFolder,
    required this.eventLabel,
    required this.startFromCurrent,
    required this.autoSwitchServer,
    required this.autoSubmit,
    required this.maxRetriesPerPerson,
    required this.serverQueue,
    required this.initialBalance,
    this.concurrency = 1,
  });
}

enum AutoPersonStatus {
  success,
  failed,
  skipped;

  String get label {
    switch (this) {
      case AutoPersonStatus.success:
        return 'Thành công';
      case AutoPersonStatus.failed:
        return 'Thất bại';
      case AutoPersonStatus.skipped:
        return 'Bỏ qua';
    }
  }
}

class AutoRunPersonLog {
  final int index;
  final String name;
  final String phone;
  final String otp;
  final String serverName;
  final int serverId;
  final int cost;
  final AutoPersonStatus status;
  final String message;
  final String? screenshotPath;
  final DateTime timestamp;

  const AutoRunPersonLog({
    required this.index,
    required this.name,
    required this.phone,
    required this.otp,
    required this.serverName,
    required this.serverId,
    required this.cost,
    required this.status,
    required this.message,
    this.screenshotPath,
    required this.timestamp,
  });
}

class AutoPilotUtils {
  static const MethodChannel _storageChannel =
      MethodChannel('abbott_helper/storage');

  static bool isWindowsPath(String path) {
    return RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path.trim());
  }

  static String friendlyFolderDisplay(String raw) {
    final s = raw.trim();
    if (s.startsWith('content://')) {
      try {
        final decoded = Uri.decodeComponent(s);
        final idx = decoded.indexOf('primary:');
        if (idx != -1) {
          final sub = decoded.substring(idx + 'primary:'.length);
          return sub.isEmpty ? 'Bộ nhớ trong' : 'Bộ nhớ trong / $sub';
        }
        final treeIdx = decoded.indexOf('/tree/');
        if (treeIdx != -1) {
          return decoded.substring(treeIdx + '/tree/'.length);
        }
      } catch (_) {}
      return 'Thư mục Android đã chọn';
    }
    return s;
  }

  static Future<String?> pickFolderAndroid() async {
    if (!Platform.isAndroid) return null;
    try {
      final uri = await _storageChannel.invokeMethod<String>('pickFolder');
      if (uri != null && uri.trim().isNotEmpty) return uri.trim();
    } catch (e) {
      debugPrint('Error picking Android folder: $e');
    }
    return null;
  }

  static Future<String?> getDefaultAndroidDir() async {
    if (!Platform.isAndroid) return null;
    try {
      final dir =
          await _storageChannel.invokeMethod<String>('getDefaultAndroidDir');
      if (dir != null && dir.trim().isNotEmpty) return dir.trim();
    } catch (e) {
      debugPrint('Error getting default Android dir: $e');
    }
    return null;
  }

  static Future<String?> saveBytesToAndroidTree({
    required String treeUri,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _storageChannel.invokeMethod<String>('saveBytesToTree', {
        'treeUri': treeUri,
        'fileName': fileName,
        'mimeType': mimeType,
        'bytes': bytes,
      });
    } catch (e) {
      debugPrint('Error saving bytes to Android tree: $e');
      return null;
    }
  }

  static String formatCurrency(int value) {
    final neg = value < 0;
    final absVal = value.abs();
    final formatted = absVal.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]}.',
    );
    return neg ? '-$formatted' : formatted;
  }

  static String removeVietnameseAccents(String input) {
    const map = {
      'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
      'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
      'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
      'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
      'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
      'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
      'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
      'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
      'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
      'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
      'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
      'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
      'đ': 'd',
      'À': 'A', 'Á': 'A', 'Ạ': 'A', 'Ả': 'A', 'Ã': 'A',
      'Â': 'A', 'Ầ': 'A', 'Ấ': 'A', 'Ậ': 'A', 'Ẩ': 'A', 'Ẫ': 'A',
      'Ă': 'A', 'Ằ': 'A', 'Ắ': 'A', 'Ặ': 'A', 'Ẳ': 'A', 'Ẵ': 'A',
      'È': 'E', 'É': 'E', 'Ẹ': 'E', 'Ẻ': 'E', 'Ẽ': 'E',
      'Ê': 'E', 'Ề': 'E', 'Ế': 'E', 'Ệ': 'E', 'Ể': 'E', 'Ễ': 'E',
      'Ì': 'I', 'Í': 'I', 'Ị': 'I', 'Ỉ': 'I', 'Ĩ': 'I',
      'Ò': 'O', 'Ó': 'O', 'Ọ': 'O', 'Ỏ': 'O', 'Õ': 'O',
      'Ô': 'O', 'Ồ': 'O', 'Ố': 'O', 'Ộ': 'O', 'Ổ': 'O', 'Ỗ': 'O',
      'Ơ': 'O', 'Ờ': 'O', 'Ớ': 'O', 'Ợ': 'O', 'Ở': 'O', 'Ỡ': 'O',
      'Ù': 'U', 'Ú': 'U', 'Ụ': 'U', 'Ủ': 'U', 'Ũ': 'U',
      'Ư': 'U', 'Ừ': 'U', 'Ứ': 'U', 'Ự': 'U', 'Ử': 'U', 'Ữ': 'U',
      'Ỳ': 'Y', 'Ý': 'Y', 'Ỵ': 'Y', 'Ỷ': 'Y', 'Ỹ': 'Y',
      'Đ': 'D',
    };
    var out = input;
    map.forEach((k, v) => out = out.replaceAll(k, v));
    return out;
  }

  static String sanitizeFileName(String raw) {
    final noAccent = removeVietnameseAccents(raw.trim());
    final cleaned = noAccent
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'unnamed' : cleaned;
  }

  /// Trích xuất ngày giờ sự kiện từ URL Abbott (tham số overTime=YYYYMMDDHHMMSS)
  /// hoặc fallback về ngày giờ hiện tại.
  static String suggestEventLabel(String url) {
    try {
      final uri = Uri.tryParse(url.trim());
      if (uri != null) {
        final overTime = uri.queryParameters['overTime'];
        final eventId = uri.queryParameters['eventRecordNumber'];
        if (overTime != null && overTime.length >= 12) {
          final yyyy = overTime.substring(0, 4);
          final mm = overTime.substring(4, 6);
          final dd = overTime.substring(6, 8);
          final hh = overTime.substring(8, 10);
          final min = overTime.substring(10, 12);
          final prefix = (eventId != null && eventId.isNotEmpty)
              ? 'EV${eventId}_'
              : '';
          return '$prefix$yyyy-$mm-${dd}_$hh-$min';
        }
      }
    } catch (_) {}

    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)}_${two(now.hour)}-${two(now.minute)}';
  }

  static String defaultScreenshotFolder() {
    if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null && userProfile.isNotEmpty) {
        return '$userProfile\\Pictures\\AbbottEventScreenshots';
      }
      return '${Directory.current.path}\\AbbottEventScreenshots';
    }
    return '/storage/emulated/0/Download/AbbottEventScreenshots';
  }

  /// Mở hộp thoại chọn thư mục gốc của Windows bằng PowerShell FolderBrowserDialog.
  static Future<String?> pickFolderWindows({String? initialDir}) async {
    if (!Platform.isWindows) return null;
    try {
      final escapedInit = (initialDir ?? '').replaceAll("'", "''");
      final script = '''
Add-Type -AssemblyName System.Windows.Forms
\$dialog = New-Object System.Windows.Forms.FolderBrowserDialog
\$dialog.Description = 'Chon thu muc luu anh chup form Abbott'
\$dialog.ShowNewFolderButton = \$true
if ('$escapedInit' -ne '' -and (Test-Path '$escapedInit')) {
    \$dialog.SelectedPath = '$escapedInit'
}
\$result = \$dialog.ShowDialog()
if (\$result -eq [System.Windows.Forms.DialogResult]::OK) {
    Write-Output \$dialog.SelectedPath
}
''';
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-STA', '-Command', script],
        stdoutEncoding: utf8,
      );
      final output = result.stdout.toString().trim();
      if (output.isNotEmpty) {
        return output;
      }
    } catch (e) {
      debugPrint('Error picking folder: $e');
    }
    return null;
  }

  /// Mở hộp thoại lưu file cấu hình JSON trên Windows.
  static Future<String?> pickSaveJsonFileWindows({
    String defaultFileName = 'abbott_config_backup.json',
  }) async {
    if (!Platform.isWindows) return null;
    try {
      final escapedName = defaultFileName.replaceAll("'", "''");
      final script = '''
Add-Type -AssemblyName System.Windows.Forms
\$dialog = New-Object System.Windows.Forms.SaveFileDialog
\$dialog.Title = 'Xuat toan bo cau hinh Abbott Helper'
\$dialog.Filter = 'JSON Config (*.json)|*.json|All Files (*.*)|*.*'
\$dialog.FileName = '$escapedName'
\$result = \$dialog.ShowDialog()
if (\$result -eq [System.Windows.Forms.DialogResult]::OK) {
    Write-Output \$dialog.FileName
}
''';
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-STA', '-Command', script],
        stdoutEncoding: utf8,
      );
      final output = result.stdout.toString().trim();
      return output.isNotEmpty ? output : null;
    } catch (e) {
      debugPrint('Error picking save json file: $e');
      return null;
    }
  }

  /// Mở hộp thoại chọn file cấu hình JSON để nhập trên Windows.
  static Future<String?> pickOpenJsonFileWindows() async {
    if (!Platform.isWindows) return null;
    try {
      const script = '''
Add-Type -AssemblyName System.Windows.Forms
\$dialog = New-Object System.Windows.Forms.OpenFileDialog
\$dialog.Title = 'Nhap cau hinh Abbott Helper (.json)'
\$dialog.Filter = 'JSON Config (*.json)|*.json|All Files (*.*)|*.*'
\$result = \$dialog.ShowDialog()
if (\$result -eq [System.Windows.Forms.DialogResult]::OK) {
    Write-Output \$dialog.FileName
}
''';
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-STA', '-Command', script],
        stdoutEncoding: utf8,
      );
      final output = result.stdout.toString().trim();
      return output.isNotEmpty ? output : null;
    } catch (e) {
      debugPrint('Error picking open json file: $e');
      return null;
    }
  }

  static Future<void> openFolderWindows(String folderPath) async {
    if (!Platform.isWindows || folderPath.trim().isEmpty) return;
    try {
      final dir = Directory(folderPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      await Process.run('explorer', [dir.path]);
    } catch (_) {}
  }

  static Future<String?> exportReportCsv({
    required String saveFolder,
    required String eventLabel,
    required List<AutoRunPersonLog> logs,
    required int initialBalance,
    required int? finalBalance,
    required int totalEstimatedSpent,
  }) async {
    try {
      final safeLabel = sanitizeFileName(eventLabel);
      final csvName = 'BAO_CAO_$safeLabel.csv';
      final buf = StringBuffer();
      // UTF-8 BOM for Excel
      buf.write('\uFEFF');
      buf.writeln(
          'STT,Ho va Ten,SDT,OTP,Server,Chi phi (d),Trang thai,Ghi chu,Anh chup,Thoi gian');
      for (final log in logs) {
        String esc(String s) => '"${s.replaceAll('"', '""')}"';
        buf.writeln([
          log.index + 1,
          esc(log.name),
          esc(log.phone),
          esc(log.otp),
          esc('${log.serverName} (ID:${log.serverId})'),
          log.cost,
          esc(log.status.label),
          esc(log.message),
          esc(log.screenshotPath ?? ''),
          esc(log.timestamp.toIso8601String()),
        ].join(','));
      }
      buf.writeln();
      buf.writeln('Tong ket,,,,,');
      buf.writeln('So du ban dau,$initialBalance');
      if (finalBalance != null) {
        buf.writeln('So du con lai,$finalBalance');
        buf.writeln('Thuc te da tru,${initialBalance - finalBalance}');
      }
      buf.writeln('Tong chi phi uoc tinh,$totalEstimatedSpent');

      if (Platform.isAndroid && saveFolder.startsWith('content://')) {
        final bytes = Uint8List.fromList(utf8.encode(buf.toString()));
        return await saveBytesToAndroidTree(
          treeUri: saveFolder,
          fileName: csvName,
          mimeType: 'text/csv',
          bytes: bytes,
        );
      }

      final dir = Directory(saveFolder);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final filePath = '${dir.path}${Platform.pathSeparator}$csvName';
      final file = File(filePath);
      await file.writeAsString(buf.toString(), encoding: utf8, flush: true);
      return filePath;
    } catch (e) {
      debugPrint('Error exporting CSV report: $e');
      return null;
    }
  }
}

class AutoRunSetupDialog extends StatefulWidget {
  final OtpProviderType provider;
  final String token;
  final int? currentServiceId;
  final int totalPeople;
  final int currentPersonIndex;
  final String currentUrl;
  final String initialSaveFolder;

  const AutoRunSetupDialog({
    super.key,
    required this.provider,
    required this.token,
    required this.currentServiceId,
    required this.totalPeople,
    required this.currentPersonIndex,
    required this.currentUrl,
    required this.initialSaveFolder,
  });

  @override
  State<AutoRunSetupDialog> createState() => _AutoRunSetupDialogState();
}

class _AutoRunSetupDialogState extends State<AutoRunSetupDialog> {
  late TextEditingController _folderController;
  late TextEditingController _eventLabelController;
  bool _startFromCurrent = false;
  bool _autoSwitchServer = true;
  bool _autoSubmit = true;
  int _concurrency = 1;

  bool _isLoading = true;
  String? _loadError;
  int _balance = 0;
  List<OtpServiceItem> _abbottServers = [];
  OtpServiceItem? _selectedServer;

  String _rawSaveFolder = '';

  @override
  void initState() {
    super.initState();
    final initial = widget.initialSaveFolder.trim();
    if (Platform.isAndroid && (initial.isEmpty || AutoPilotUtils.isWindowsPath(initial))) {
      _rawSaveFolder = AutoPilotUtils.defaultScreenshotFolder();
      _folderController = TextEditingController(text: _rawSaveFolder);
      AutoPilotUtils.getDefaultAndroidDir().then((dir) {
        if (dir != null && mounted && _rawSaveFolder == AutoPilotUtils.defaultScreenshotFolder()) {
          setState(() {
            _rawSaveFolder = dir;
            _folderController.text = AutoPilotUtils.friendlyFolderDisplay(dir);
          });
        }
      });
    } else {
      _rawSaveFolder = initial.isNotEmpty
          ? initial
          : AutoPilotUtils.defaultScreenshotFolder();
      _folderController = TextEditingController(
        text: AutoPilotUtils.friendlyFolderDisplay(_rawSaveFolder),
      );
    }
    _eventLabelController = TextEditingController(
      text: AutoPilotUtils.suggestEventLabel(widget.currentUrl),
    );
    _startFromCurrent = false;
    _loadBalanceAndServers();
  }

  @override
  void dispose() {
    _folderController.dispose();
    _eventLabelController.dispose();
    super.dispose();
  }

  int get _peopleToRunCount {
    if (widget.totalPeople <= 0) return 0;
    if (_startFromCurrent) {
      return (widget.totalPeople - widget.currentPersonIndex)
          .clamp(0, widget.totalPeople);
    }
    return widget.totalPeople;
  }

  int get _unitPrice {
    if (_selectedServer != null && _selectedServer!.price > 0) {
      return _selectedServer!.price;
    }
    if (_abbottServers.isNotEmpty && _abbottServers.first.price > 0) {
      return _abbottServers.first.price;
    }
    return 2000; // Fallback ước tính mặc định nếu API không trả giá
  }

  int get _estimatedCost => _peopleToRunCount * _unitPrice;

  Future<void> _loadBalanceAndServers() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final results = await Future.wait([
        OtpService.fetchBalance(provider: widget.provider, token: widget.token),
        OtpService.fetchServices(provider: widget.provider, token: widget.token),
      ]);
      final bal = results[0] as int;
      final services = results[1] as List<OtpServiceItem>;
      final abbott = services
          .where((s) => s.name.toLowerCase().contains('abbott'))
          .toList();
      // Sắp xếp tăng dần theo giá (rẻ nhất lên đầu)
      abbott.sort((a, b) {
        final pa = a.price > 0 ? a.price : 999999;
        final pb = b.price > 0 ? b.price : 999999;
        return pa.compareTo(pb);
      });

      OtpServiceItem? chosen;
      if (widget.currentServiceId != null) {
        for (final s in abbott) {
          if (s.id == widget.currentServiceId) {
            chosen = s;
            break;
          }
        }
      }
      chosen ??= abbott.isNotEmpty ? abbott.first : null;

      if (mounted) {
        setState(() {
          _balance = bal;
          _abbottServers = abbott;
          _selectedServer = chosen;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e.toString().replaceFirst('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  List<OtpServiceItem> _buildServerQueue() {
    if (_abbottServers.isEmpty) {
      if (widget.currentServiceId != null) {
        return [
          OtpServiceItem(
            id: widget.currentServiceId!,
            name: 'Abbott',
            price: _unitPrice,
          ),
        ];
      }
      return [];
    }
    final queue = List<OtpServiceItem>.from(_abbottServers);
    if (_selectedServer != null) {
      queue.removeWhere((s) => s.id == _selectedServer!.id);
      queue.insert(0, _selectedServer!);
    }
    return queue;
  }

  @override
  Widget build(BuildContext context) {
    final count = _peopleToRunCount;
    final estCost = _estimatedCost;
    final isEnough = _balance >= estCost;
    final deficit = estCost - _balance;
    final maxAffordable = _unitPrice > 0 ? (_balance ~/ _unitPrice) : 0;

    return Dialog(
      backgroundColor: const Color(0xFF101827),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 700),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF5EEAD4).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(Icons.smart_toy_rounded,
                        color: Color(0xFF5EEAD4), size: 18),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Auto-Pilot • Chạy Tự Động',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Colors.white),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Nguồn: ${widget.provider.displayName} • Tự thuê số, OTP, chụp ảnh & gửi',
                          style: const TextStyle(
                              fontSize: 10.5, color: Colors.white54),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded,
                        size: 18, color: Color(0xFF5EEAD4)),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Kiểm tra lại số dư & giá server',
                    onPressed: _isLoading ? null : _loadBalanceAndServers,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded,
                        size: 19, color: Colors.white54),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. Khối Ước tính chi phí & Kiểm tra số dư
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _isLoading
                              ? Colors.white.withValues(alpha: 0.05)
                              : (_loadError != null
                                  ? Colors.redAccent.withValues(alpha: 0.12)
                                  : (isEnough
                                      ? const Color(0xFF10B981)
                                          .withValues(alpha: 0.12)
                                      : Colors.orange.withValues(alpha: 0.14))),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _isLoading
                                ? Colors.white12
                                : (_loadError != null
                                    ? Colors.redAccent.withValues(alpha: 0.4)
                                    : (isEnough
                                        ? const Color(0xFF10B981)
                                            .withValues(alpha: 0.45)
                                        : Colors.orange
                                            .withValues(alpha: 0.55))),
                          ),
                        ),
                        child: _isLoading
                            ? const Row(
                                children: [
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF5EEAD4)),
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    'Đang kiểm tra số dư tài khoản & giá thuê SIM...',
                                    style: TextStyle(
                                        fontSize: 12, color: Colors.white70),
                                  ),
                                ],
                              )
                            : _loadError != null
                                ? Text(
                                    'Lỗi kiểm tra tài khoản: $_loadError',
                                    style: const TextStyle(
                                        fontSize: 12, color: Colors.redAccent),
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            isEnough
                                                ? Icons.check_circle_rounded
                                                : Icons
                                                    .warning_amber_rounded,
                                            size: 18,
                                            color: isEnough
                                                ? const Color(0xFF34D399)
                                                : Colors.amber,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              isEnough
                                                  ? 'Số dư ĐỦ để chạy toàn bộ $count người!'
                                                  : 'Số dư KHÔNG ĐỦ! Thiếu khoảng ${AutoPilotUtils.formatCurrency(deficit)} đ',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.bold,
                                                color: isEnough
                                                    ? const Color(0xFF34D399)
                                                    : Colors.amber,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      _metricRow(
                                        'Số dư hiện có (${widget.provider.displayName}):',
                                        '${AutoPilotUtils.formatCurrency(_balance)} đ',
                                        highlightColor: const Color(0xFF5EEAD4),
                                      ),
                                      _metricRow(
                                        'Ước tính chi phí ($count người × ${AutoPilotUtils.formatCurrency(_unitPrice)} đ/SIM):',
                                        '${AutoPilotUtils.formatCurrency(estCost)} đ',
                                        highlightColor: isEnough
                                            ? Colors.white
                                            : Colors.amber,
                                      ),
                                      _metricRow(
                                        isEnough
                                            ? 'Số dư còn lại dự kiến:'
                                            : 'Số người tối đa chạy được với số dư hiện tại:',
                                        isEnough
                                            ? '${AutoPilotUtils.formatCurrency(_balance - estCost)} đ'
                                            : '~$maxAffordable / $count người',
                                        highlightColor: isEnough
                                            ? const Color(0xFF34D399)
                                            : Colors.orangeAccent,
                                      ),
                                    ],
                                  ),
                      ),
                      const SizedBox(height: 12),

                      // 2. Chọn Server khởi điểm (sắp xếp rẻ nhất lên đầu)
                      if (_abbottServers.isNotEmpty) ...[
                        DropdownButtonFormField<int>(
                          initialValue: _selectedServer?.id,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF1E293B),
                          decoration: const InputDecoration(
                            labelText:
                                'Server bắt đầu (ưu tiên rẻ nhất lên đầu)',
                            prefixIcon: Icon(Icons.dns_rounded, size: 18),
                            isDense: true,
                          ),
                          items: _abbottServers.map((s) {
                            final priceStr = s.price > 0
                                ? '${AutoPilotUtils.formatCurrency(s.price)} đ'
                                : 'Chưa rõ giá';
                            return DropdownMenuItem<int>(
                              value: s.id,
                              child: Text(
                                '${s.displayName} — $priceStr (ID: ${s.id})',
                                style: const TextStyle(fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (id) {
                            if (id == null) return;
                            setState(() {
                              _selectedServer = _abbottServers
                                  .firstWhere((s) => s.id == id);
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                      ],

                      // 3. Phạm vi danh sách (chỉ hiện chọn khi đang đứng từ người #2 trở đi)
                      if (widget.currentPersonIndex > 0) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.people_alt_rounded,
                                  size: 16, color: Color(0xFF5EEAD4)),
                              const SizedBox(width: 6),
                              const Text('Chạy:',
                                  style: TextStyle(
                                      fontSize: 11.5, color: Colors.white70)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: SegmentedButton<bool>(
                                  showSelectedIcon: false,
                                  style: ButtonStyle(
                                    visualDensity: VisualDensity.compact,
                                    textStyle: WidgetStateProperty.all(
                                        const TextStyle(fontSize: 10.5)),
                                  ),
                                  segments: [
                                    ButtonSegment(
                                      value: false,
                                      label: Text('Từ #1 (${widget.totalPeople})'),
                                    ),
                                    ButtonSegment(
                                      value: true,
                                      label: Text(
                                          'Từ #${widget.currentPersonIndex + 1} (${widget.totalPeople - widget.currentPersonIndex})'),
                                    ),
                                  ],
                                  selected: {_startFromCurrent},
                                  onSelectionChanged: (s) =>
                                      setState(() => _startFromCurrent = s.first),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],

                      // 4. Thư mục lưu ảnh chụp (hỗ trợ chọn thư mục cả Windows & Android)
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _folderController,
                              readOnly: _rawSaveFolder.startsWith('content://'),
                              onChanged: (val) {
                                if (!_rawSaveFolder.startsWith('content://')) {
                                  _rawSaveFolder = val.trim();
                                }
                              },
                              style: const TextStyle(fontSize: 11.5),
                              decoration: const InputDecoration(
                                labelText: 'Thư mục lưu ảnh & báo cáo',
                                prefixIcon:
                                    Icon(Icons.folder_open_rounded, size: 17),
                                isDense: true,
                              ),
                            ),
                          ),
                          if (Platform.isWindows || Platform.isAndroid) ...[
                            const SizedBox(width: 6),
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                final picked = Platform.isWindows
                                    ? await AutoPilotUtils.pickFolderWindows(
                                        initialDir: _rawSaveFolder,
                                      )
                                    : await AutoPilotUtils.pickFolderAndroid();
                                if (picked != null && mounted) {
                                  setState(() {
                                    _rawSaveFolder = picked;
                                    _folderController.text =
                                        AutoPilotUtils.friendlyFolderDisplay(
                                            picked);
                                  });
                                }
                              },
                              style: FilledButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                minimumSize: const Size(0, 40),
                              ),
                              icon: const Icon(
                                  Icons.drive_folder_upload_rounded,
                                  size: 16),
                              label: const Text('Chọn',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),

                      // 5. Tên / Ngày giờ sự kiện để gắn vào tên file ảnh
                      TextField(
                        controller: _eventLabelController,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          labelText:
                              'Ngày giờ / Tên sự kiện (gắn vào tên file ảnh)',
                          hintText: 'VD: 2026-12-30_14-00_HoiThaoQuangNgai',
                          prefixIcon: Icon(Icons.event_note_rounded, size: 18),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),

                      // 6. Chế độ chạy (Tuần tự / Song song cùng lúc)
                      if (Platform.isWindows) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.bolt_rounded,
                                      size: 17, color: Color(0xFFFDE047)),
                                  SizedBox(width: 6),
                                  Text(
                                    'Số luồng chạy cùng lúc:',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final opt in [
                                    (1, 'Tuần tự (1)'),
                                    (3, '3 luồng'),
                                    (5, '5 luồng'),
                                    (10, '10 luồng'),
                                    (999, 'Tất cả cùng lúc'),
                                  ])
                                    ChoiceChip(
                                      label: Text(opt.$2,
                                          style:
                                              const TextStyle(fontSize: 11)),
                                      selected: _concurrency == opt.$1,
                                      onSelected: (_) => setState(
                                          () => _concurrency = opt.$1),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],

                      // 7. Tùy chọn tự động
                      SwitchListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 4),
                        value: _autoSwitchServer,
                        onChanged: (v) => setState(() => _autoSwitchServer = v),
                        title: const Text(
                          'Tự đổi sang Server rẻ tiếp theo nếu hết số / quá hạn OTP',
                          style: TextStyle(fontSize: 12, color: Colors.white),
                        ),
                        subtitle: Text(
                          _abbottServers.length > 1
                              ? 'Tìm thấy ${_abbottServers.length} server Abbott (sẽ tự hủy đơn hoàn tiền và chuyển server)'
                              : 'Sẽ tự hủy đơn hoàn tiền và thử lại nếu quá thời gian chờ OTP',
                          style: const TextStyle(
                              fontSize: 10.5, color: Colors.white54),
                        ),
                      ),
                      SwitchListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 4),
                        value: _autoSubmit,
                        onChanged: (v) => setState(() => _autoSubmit = v),
                        title: const Text(
                          'Tự động bấm Gửi form sau khi chụp ảnh & chuyển người tiếp theo',
                          style: TextStyle(fontSize: 12, color: Colors.white),
                        ),
                        subtitle: const Text(
                          'Nếu tắt: Bot chỉ điền thông tin + chụp ảnh rồi tạm dừng để bạn kiểm tra tay',
                          style: TextStyle(
                              fontSize: 10.5, color: Colors.white54),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Hủy'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (_isLoading || count <= 0)
                          ? null
                          : () {
                              final queue = _buildServerQueue();
                              if (queue.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'Chưa tìm thấy Server dịch vụ Abbott nào!'),
                                  ),
                                );
                                return;
                              }
                              final finalFolder = _rawSaveFolder.trim().isNotEmpty
                                  ? _rawSaveFolder.trim()
                                  : AutoPilotUtils.defaultScreenshotFolder();
                              Navigator.pop(
                                context,
                                AutoRunConfig(
                                  saveFolder: finalFolder,
                                  eventLabel: _eventLabelController.text
                                          .trim()
                                          .isEmpty
                                      ? AutoPilotUtils.suggestEventLabel(
                                          widget.currentUrl)
                                      : _eventLabelController.text.trim(),
                                  startFromCurrent: _startFromCurrent,
                                  autoSwitchServer: _autoSwitchServer,
                                  autoSubmit: _autoSubmit,
                                  maxRetriesPerPerson:
                                      queue.length > 3 ? queue.length : 3,
                                  serverQueue: queue,
                                  initialBalance: _balance,
                                  concurrency: _concurrency >= 999
                                      ? count
                                      : _concurrency,
                                ),
                              );
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: isEnough
                            ? const Color(0xFF5EEAD4)
                            : Colors.amber.shade600,
                        foregroundColor: const Color(0xFF06211D),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(
                        isEnough
                            ? 'Bắt đầu ($count người)'
                            : 'Vẫn chạy ($count người)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metricRow(String label, String value, {Color? highlightColor}) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: highlightColor ?? Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class AutoRunReportDialog extends StatelessWidget {
  final List<AutoRunPersonLog> logs;
  final int initialBalance;
  final int? finalBalance;
  final int totalRecordedSpent;
  final String saveFolder;
  final String? csvReportPath;
  final bool wasStoppedEarly;

  const AutoRunReportDialog({
    super.key,
    required this.logs,
    required this.initialBalance,
    required this.finalBalance,
    required this.totalRecordedSpent,
    required this.saveFolder,
    required this.csvReportPath,
    required this.wasStoppedEarly,
  });

  @override
  Widget build(BuildContext context) {
    final successCount =
        logs.where((l) => l.status == AutoPersonStatus.success).length;
    final failCount =
        logs.where((l) => l.status == AutoPersonStatus.failed).length;
    final actualDeducted = finalBalance != null
        ? (initialBalance - finalBalance!)
        : totalRecordedSpent;

    return Dialog(
      backgroundColor: const Color(0xFF101827),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    wasStoppedEarly
                        ? Icons.stop_circle_rounded
                        : Icons.task_alt_rounded,
                    color: wasStoppedEarly
                        ? Colors.orangeAccent
                        : const Color(0xFF34D399),
                    size: 24,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      wasStoppedEarly
                          ? 'Báo cáo phiên chạy tự động (Đã dừng sớm)'
                          : 'Hoàn tất chạy tự động!',
                      style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.white),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded,
                        size: 20, color: Colors.white54),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Summary cards
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.1)),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        _statBox('Thành công', '$successCount / ${logs.length}',
                            const Color(0xFF34D399)),
                        const SizedBox(width: 8),
                        _statBox('Thất bại', '$failCount',
                            failCount > 0 ? Colors.redAccent : Colors.white54),
                        const SizedBox(width: 8),
                        _statBox(
                          'Tổng tiền đã chi',
                          '${AutoPilotUtils.formatCurrency(actualDeducted)} đ',
                          const Color(0xFFFDE047),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Số dư trước khi chạy: ${AutoPilotUtils.formatCurrency(initialBalance)} đ',
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.white70),
                        ),
                        if (finalBalance != null)
                          Text(
                            'Số dư còn lại: ${AutoPilotUtils.formatCurrency(finalBalance!)} đ',
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF5EEAD4)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Thư mục lưu ảnh: ${AutoPilotUtils.friendlyFolderDisplay(saveFolder)}',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white54),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: logs.isEmpty
                    ? const Center(
                        child: Text('Chưa có lượt chạy nào được ghi nhận.',
                            style: TextStyle(color: Colors.white54)),
                      )
                    : ListView.separated(
                        itemCount: logs.length,
                        separatorBuilder: (_, __) =>
                            const Divider(height: 1, color: Colors.white10),
                        itemBuilder: (context, i) {
                          final item = logs[i];
                          final ok = item.status == AutoPersonStatus.success;
                          return ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 13,
                              backgroundColor: ok
                                  ? const Color(0xFF10B981)
                                      .withValues(alpha: 0.2)
                                  : Colors.redAccent.withValues(alpha: 0.2),
                              child: Icon(
                                ok ? Icons.check_rounded : Icons.close_rounded,
                                size: 15,
                                color: ok
                                    ? const Color(0xFF34D399)
                                    : Colors.redAccent,
                              ),
                            ),
                            title: Text(
                              '#${item.index + 1} ${item.name}',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white),
                            ),
                            subtitle: Text(
                              'SĐT: ${item.phone.isEmpty ? "—" : item.phone} • OTP: ${item.otp.isEmpty ? "—" : item.otp} • ${item.serverName}\n${item.message}',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white60),
                            ),
                            trailing: Text(
                              '${AutoPilotUtils.formatCurrency(item.cost)} đ',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: item.cost > 0
                                    ? const Color(0xFFFDE047)
                                    : Colors.white54,
                              ),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (Platform.isWindows)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          AutoPilotUtils.openFolderWindows(saveFolder),
                      icon: const Icon(Icons.folder_open_rounded, size: 16),
                      label: const Text('Mở thư mục ảnh'),
                    ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Đóng'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statBox(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Column(
          children: [
            Text(label,
                style: const TextStyle(fontSize: 10.5, color: Colors.white70)),
            const SizedBox(height: 2),
            Text(value,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w900,
                    color: color)),
          ],
        ),
      ),
    );
  }
}
