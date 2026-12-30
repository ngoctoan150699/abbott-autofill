import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform, Process;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_web;

import 'app_preferences.dart';
import 'auto_pilot.dart';
import 'otp_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppPreferences.init();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Abbott Event Helper',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5EEAD4),
          brightness: Brightness.dark,
          primary: const Color(0xFF5EEAD4),
          secondary: const Color(0xFFF0ABFC),
          surface: const Color(0xFF101827),
        ),
        scaffoldBackgroundColor: const Color(0xFF07111F),
        fontFamily: 'Roboto',
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white.withOpacity(0.08),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: Colors.white.withOpacity(0.12)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: Colors.white.withOpacity(0.12)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFF5EEAD4), width: 1.4),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        ),
      ),
      home: const MainScreen(),
    );
  }
}

const List<String> kDefaultHospitals = [
  'BENH VIEN DA KHOA TINH QUANG NGAI',
  'BENH VIEN SAN NHI TINH QUANG NGAI',
  'BENH VIEN DA KHOA PHUC HUNG',
  'BENH VIEN NOI TIET TINH QUANG NGAI',
];

class _ParallelWorkerSlot {
  final int id;
  final win_web.WebviewController controller;
  final GlobalKey repaintKey;
  bool initialized = false;
  String personName = 'Đang chờ...';
  String status = 'Khởi tạo';

  _ParallelWorkerSlot({
    required this.id,
    required this.controller,
    required this.repaintKey,
  });
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  final TextEditingController _urlController = TextEditingController();

  OtpProviderType _otpProvider = OtpProviderType.viotp;
  final TextEditingController _viotpTokenController = TextEditingController();
  final TextEditingController _hupsmsTokenController = TextEditingController();

  int? _viotpServiceId;
  int? _hupsmsServiceId;

  String _viotpBalance = '';
  String _hupsmsBalance = '';

  String get _activeProviderName => _otpProvider.displayName;
  String get _activeBalance => _otpProvider == OtpProviderType.hupsms ? _hupsmsBalance : _viotpBalance;
  String get _activeToken => _otpProvider == OtpProviderType.hupsms
      ? _hupsmsTokenController.text.trim()
      : _viotpTokenController.text.trim();
  int? get _activeServiceId => _otpProvider == OtpProviderType.hupsms
      ? _hupsmsServiceId
      : _viotpServiceId;
  set _activeServiceId(int? id) {
    if (_otpProvider == OtpProviderType.hupsms) {
      _hupsmsServiceId = id;
    } else {
      _viotpServiceId = id;
    }
  }

  WebViewController? _webViewController;
  win_web.WebviewController? _windowsWebviewController;
  bool _isWindowsWebviewInitialized = false;
  bool _isPageLoading = false;
  bool _isLoadingBalance = false;
  final FocusNode _urlFocusNode = FocusNode();

  bool _isLoadingService = false;
  bool _isGettingPhone = false;
  bool _isGettingOtp = false;

  Timer? _otpTimer;
  int _otpTimeoutSeconds = 60;

  String _currentPhoneNumber = '';
  String _currentRequestId = '';
  String _currentOtp = '';
  String _otpStatusText = '';

  final GlobalKey _webViewRepaintKey = GlobalKey();
  String _originalEventUrl = '';
  String _screenshotSaveFolder = '';
  bool _isAutoRunning = false;
  bool _isAutoPaused = false;
  bool _autoStopRequested = false;
  String _autoStatusText = '';
  int _autoDoneCount = 0;
  int _autoTotalCount = 0;
  int _autoTotalSpent = 0;
  String _autoActiveServerLabel = '';
  bool _isMobilePanelExpanded = false;
  final List<_ParallelWorkerSlot> _parallelWorkers = [];

  List<String> _hospitals = List.from(kDefaultHospitals);
  String _selectedHospital = kDefaultHospitals.first;

  List<Map<String, String>> _people = [];
  int _currentPersonIndex = 0;
  Map<String, bool> _fillEnabled = {
    'name': true,
    'attendeeRole': true,
    'hospital': true,
    'department': true,
    'role': true,
    'agreement': true,
  };
  Map<String, int> _fillDelayMs = {
    'name': 700,
    'attendeeRole': 700,
    'hospital': 1800,
    'department': 700,
    'role': 700,
    'agreement': 700,
  };

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _initWindowsWebview();
    } else if (WebViewPlatform.instance != null) {
      _webViewController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (String url) {
              if (mounted) setState(() => _isPageLoading = true);
              _webViewController?.runJavaScript('''
                navigator.geolocation.getCurrentPosition = function(success, error, options) {
                    success({
                        coords: { latitude: 15.114757, longitude: 108.791015, accuracy: 10 },
                        timestamp: Date.now()
                    });
                };
                navigator.geolocation.watchPosition = function(success, error, options) {
                    navigator.geolocation.getCurrentPosition(success, error, options);
                    return 1;
                };
              ''');
            },
            onPageFinished: (String url) {
              if (mounted) setState(() => _isPageLoading = false);
            },
          ),
        );
    }
    _loadPreferences();
  }

  Future<void> _initWindowsWebview() async {
    try {
      final controller = win_web.WebviewController();
      await controller.initialize();
      await controller.addScriptToExecuteOnDocumentCreated('''
        navigator.geolocation.getCurrentPosition = function(success, error, options) {
            success({
                coords: { latitude: 15.114757, longitude: 108.791015, accuracy: 10 },
                timestamp: Date.now()
            });
        };
        navigator.geolocation.watchPosition = function(success, error, options) {
            navigator.geolocation.getCurrentPosition(success, error, options);
            return 1;
        };
      ''');

      controller.loadingState.listen((state) {
        if (mounted) {
          setState(() {
            _isPageLoading = (state == win_web.LoadingState.loading);
          });
        }
        if (state == win_web.LoadingState.navigationCompleted) {
          controller.executeScript('''
            navigator.geolocation.getCurrentPosition = function(success, error, options) {
                success({
                    coords: { latitude: 15.114757, longitude: 108.791015, accuracy: 10 },
                    timestamp: Date.now()
                });
            };
            navigator.geolocation.watchPosition = function(success, error, options) {
                navigator.geolocation.getCurrentPosition(success, error, options);
                return 1;
            };
          ''');
        }
      });

      controller.url.listen((url) {
        if (url.isNotEmpty && url != 'about:blank' && mounted) {
          if (!_urlFocusNode.hasFocus && _urlController.text != url) {
            setState(() {
              _urlController.text = url;
            });
          }
        }
      });

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _windowsWebviewController = controller;
        _isWindowsWebviewInitialized = true;
      });

      final currentUrl = _urlController.text.trim();
      if (currentUrl.isNotEmpty) {
        _loadUrl(silent: true);
      }
    } catch (e) {
      debugPrint('Error initializing Windows WebView: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi khởi tạo WebView trên Windows: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _cancelOtpTimer();
    _urlController.dispose();
    _viotpTokenController.dispose();
    _hupsmsTokenController.dispose();
    _urlFocusNode.dispose();
    _windowsWebviewController?.dispose();
    super.dispose();
  }

  void _cancelOtpTimer() {
    _otpTimer?.cancel();
    _otpTimer = null;
  }

  void _cancelOtpWaiting() {
    _cancelOtpTimer();
    final orderId = _currentRequestId;
    final provider = _otpProvider;
    final token = _activeToken;

    if (mounted) {
      setState(() {
        _isGettingOtp = false;
        _otpStatusText = 'Đã dừng chờ';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã dừng chờ OTP.')),
      );

      // Nếu là HupSMS, tự động gửi yêu cầu hủy đơn để hoàn tiền nhanh
      if (provider == OtpProviderType.hupsms && orderId.isNotEmpty && token.isNotEmpty) {
        OtpService.cancelRental(provider: provider, token: token, orderId: orderId).then((refunded) {
          if (refunded && mounted) {
            _fetchBalance();
          }
        }).catchError((_) {});
      }
    }
  }

  Future<void> _loadPreferences() async {
    final viotpToken = await AppPreferences.getString('viotp_token');
    final hupsmsToken = await AppPreferences.getString('hupsms_token');
    final selectedProvider = await AppPreferences.getString('selected_otp_provider');
    final savedViotpServiceId = await AppPreferences.getString('viotp_service_id');
    final savedHupsmsServiceId = await AppPreferences.getString('hupsms_service_id');
    final lastUrl = await AppPreferences.getString('last_url');
    final savedOriginalUrl =
        await AppPreferences.getString('original_event_url');
    final peopleData = await AppPreferences.getString('people_data');
    final fillSettings = await AppPreferences.getString('fill_settings');
    final hospitalsData = await AppPreferences.getString('hospital_list');
    final defaultHospital = await AppPreferences.getString('default_hospital');
    final otpTimeoutStr = await AppPreferences.getString('otp_timeout_seconds');
    final savedScreenshotFolder =
        await AppPreferences.getString('screenshot_save_folder');

    setState(() {
      _otpProvider = OtpProviderType.fromString(selectedProvider);

      if (viotpToken != null && viotpToken != 'de6faac93d8d4f3294070fe48a11224b') {
        _viotpTokenController.text = viotpToken;
      } else {
        _viotpTokenController.text = '';
      }
      _hupsmsTokenController.text = hupsmsToken ?? '';

      if (savedViotpServiceId != null && int.tryParse(savedViotpServiceId) != null) {
        _viotpServiceId = int.parse(savedViotpServiceId);
      }
      if (savedHupsmsServiceId != null && int.tryParse(savedHupsmsServiceId) != null) {
        _hupsmsServiceId = int.parse(savedHupsmsServiceId);
      }
      _urlController.text = lastUrl ?? '';
      _originalEventUrl = (savedOriginalUrl != null && savedOriginalUrl.isNotEmpty)
          ? savedOriginalUrl
          : (lastUrl ?? '');

      if (otpTimeoutStr != null && otpTimeoutStr.isNotEmpty) {
        _otpTimeoutSeconds = int.tryParse(otpTimeoutStr) ?? 60;
      }
      if (savedScreenshotFolder != null && savedScreenshotFolder.isNotEmpty) {
        _screenshotSaveFolder = savedScreenshotFolder;
      } else {
        _screenshotSaveFolder = AutoPilotUtils.defaultScreenshotFolder();
      }

      if (hospitalsData != null && hospitalsData.isNotEmpty) {
        try {
          final List<dynamic> decodedHosp = jsonDecode(hospitalsData);
          _hospitals = decodedHosp
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
          for (final h in kDefaultHospitals) {
            if (!_hospitals.contains(h)) {
              _hospitals.add(h);
            }
          }
        } catch (_) {
          _hospitals = List.from(kDefaultHospitals);
        }
      } else {
        _hospitals = List.from(kDefaultHospitals);
      }

      if (defaultHospital != null && defaultHospital.isNotEmpty) {
        _selectedHospital = defaultHospital;
        if (!_hospitals.contains(_selectedHospital)) {
          _hospitals.insert(0, _selectedHospital);
        }
      } else {
        _selectedHospital =
            _hospitals.isNotEmpty ? _hospitals.first : kDefaultHospitals.first;
      }

      if (peopleData != null && peopleData.isNotEmpty) {
        try {
          final List<dynamic> decoded = jsonDecode(peopleData);
          _people = decoded.map((e) {
            final m = Map<String, String>.from(e);
            if (m['hospital'] == null || m['hospital']!.isEmpty) {
              m['hospital'] = _selectedHospital;
            }
            m['otherDepartment'] ??= '';
            if (m['department'] != null &&
                m['department']!.isNotEmpty &&
                !kDepartments.contains(m['department'])) {
              if (m['otherDepartment']!.isEmpty) {
                m['otherDepartment'] = m['department']!;
              }
              m['department'] = 'Khac';
            }
            return m;
          }).toList();
        } catch (_) {
          _people = [];
        }
      } else {
        _people = [];
      }
      if (fillSettings != null && fillSettings.isNotEmpty) {
        try {
          final decoded = Map<String, dynamic>.from(jsonDecode(fillSettings));
          _fillEnabled.addAll(
              Map<String, dynamic>.from(decoded['enabled'] ?? {})
                  .map((key, value) => MapEntry(key, value == true)));
          _fillDelayMs.addAll(Map<String, dynamic>.from(decoded['delays'] ?? {})
              .map((key, value) => MapEntry(
                  key, (value as num).toInt().clamp(0, 10000).toInt())));
        } catch (_) {}
      }
    });
    _fetchBalance();
    if (_urlController.text.isNotEmpty) {
      _loadUrl(silent: true);
    }
    _savePreferences();
  }

  Future<void> _savePreferences() async {
    await AppPreferences.setString('selected_otp_provider', _otpProvider.id);
    await AppPreferences.setString('viotp_token', _viotpTokenController.text);
    if (_viotpServiceId != null) {
      await AppPreferences.setString(
          'viotp_service_id', _viotpServiceId.toString());
    }
    await AppPreferences.setString('hupsms_token', _hupsmsTokenController.text);
    if (_hupsmsServiceId != null) {
      await AppPreferences.setString(
          'hupsms_service_id', _hupsmsServiceId.toString());
    }
    await AppPreferences.setString('last_url', _urlController.text);
    await AppPreferences.setString('original_event_url', _originalEventUrl);
    await AppPreferences.setString('hospital_list', jsonEncode(_hospitals));
    await AppPreferences.setString('default_hospital', _selectedHospital);
    await AppPreferences.setString(
        'otp_timeout_seconds', _otpTimeoutSeconds.toString());
    await AppPreferences.setString(
        'screenshot_save_folder', _screenshotSaveFolder);
    final peopleJson = jsonEncode(_people);
    await AppPreferences.setString('people_data', peopleJson);
    await AppPreferences.setString(
        'fill_settings',
        jsonEncode({
          'enabled': _fillEnabled,
          'delays': _fillDelayMs,
        }));
  }

  bool get _isWebviewAvailable {
    if (Platform.isWindows) {
      return _windowsWebviewController != null && _isWindowsWebviewInitialized;
    }
    return _webViewController != null;
  }

  Future<void> _runScriptInWeb(String script) async {
    if (Platform.isWindows) {
      if (_windowsWebviewController != null && _isWindowsWebviewInitialized) {
        await _windowsWebviewController!.executeScript(script);
      }
    } else {
      if (_webViewController != null) {
        await _webViewController!.runJavaScript(script);
      }
    }
  }

  Future<dynamic> _runScriptReturningResult(String script) async {
    if (Platform.isWindows) {
      if (_windowsWebviewController != null && _isWindowsWebviewInitialized) {
        return await _windowsWebviewController!.executeScript(script);
      }
      return null;
    } else {
      if (_webViewController != null) {
        return await _webViewController!.runJavaScriptReturningResult(script);
      }
      return null;
    }
  }

  void _loadUrl({bool silent = false}) {
    final url = _urlController.text.trim();
    if (url.isNotEmpty) {
      Uri uri = Uri.parse(url);
      if (!uri.hasScheme) {
        uri = Uri.parse('https://$url');
      }
      if (!silent ||
          _originalEventUrl.isEmpty ||
          url.contains('checkScanSource')) {
        _originalEventUrl = uri.toString();
      }
      if (Platform.isWindows) {
        if (_windowsWebviewController != null && _isWindowsWebviewInitialized) {
          _windowsWebviewController!.loadUrl(uri.toString());
        } else if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'WebView trên Windows đang khởi tạo, vui lòng thử lại sau giây lát.'),
            ),
          );
        }
      } else {
        if (_webViewController != null) {
          _webViewController!.loadRequest(uri);
        } else if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('WebView chỉ hoạt động trên Android và Windows.'),
            ),
          );
        }
      }
      _savePreferences();
    }
  }

  Future<void> _goBack() async {
    if (Platform.isWindows) {
      if (_windowsWebviewController != null && _isWindowsWebviewInitialized) {
        await _windowsWebviewController!.goBack();
      }
    } else {
      if (_webViewController != null && await _webViewController!.canGoBack()) {
        await _webViewController!.goBack();
      }
    }
  }

  Future<void> _goForward() async {
    if (Platform.isWindows) {
      if (_windowsWebviewController != null && _isWindowsWebviewInitialized) {
        await _windowsWebviewController!.goForward();
      }
    } else {
      if (_webViewController != null && await _webViewController!.canGoForward()) {
        await _webViewController!.goForward();
      }
    }
  }

  Future<void> _reloadPage() async {
    if (Platform.isWindows) {
      if (_windowsWebviewController != null && _isWindowsWebviewInitialized) {
        await _windowsWebviewController!.reload();
      }
    } else {
      if (_webViewController != null) {
        await _webViewController!.reload();
      }
    }
  }

  Future<void> _reloadOriginalEventUrl({bool showNotice = false}) async {
    final target = _originalEventUrl.trim().isNotEmpty
        ? _originalEventUrl.trim()
        : _urlController.text.trim();
    if (target.isEmpty) return;
    if (mounted) {
      setState(() {
        _urlController.text = target;
      });
    }
    await _resetToPhonePage(target);
    if (showNotice && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã quay về trang nhập SĐT (link gốc)!'),
        ),
      );
    }
  }

  void _openInExternalBrowser() {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    Uri uri = Uri.parse(url);
    if (!uri.hasScheme) {
      uri = Uri.parse('https://$url');
    }
    if (Platform.isWindows) {
      Process.run('cmd', ['/c', 'start', '', uri.toString()]);
    }
  }

  void _switchOtpProvider(OtpProviderType newProvider) {
    if (_otpProvider == newProvider) return;
    setState(() {
      _otpProvider = newProvider;
      _currentPhoneNumber = '';
      _currentRequestId = '';
      _currentOtp = '';
      _otpStatusText = '';
      _isGettingOtp = false;
      _isGettingPhone = false;
    });
    _cancelOtpTimer();
    AppPreferences.setString('selected_otp_provider', newProvider.id);
    _fetchBalance();
  }

  Future<void> _fetchBalance({bool showFeedback = false}) async {
    final token = _activeToken;
    final provider = _otpProvider;
    final providerName = _activeProviderName;

    if (token.isEmpty) {
      if (showFeedback && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Vui lòng nhập Token/API key của $providerName trong Cài đặt!')),
        );
      }
      return;
    }
    setState(() => _isLoadingBalance = true);
    try {
      final balNum = await OtpService.fetchBalance(provider: provider, token: token);
      final formatted = '${_formatCurrency(balNum)} đ';
      if (mounted) {
        setState(() {
          if (provider == OtpProviderType.hupsms) {
            _hupsmsBalance = formatted;
          } else {
            _viotpBalance = formatted;
          }
        });
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Số dư $providerName: $formatted')),
          );
        }
      }
    } catch (e) {
      if (mounted && showFeedback) {
        final err = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi số dư $providerName: $err')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoadingBalance = false);
      }
    }
  }

  String _formatCurrency(int value) {
    return value.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]}.',
    );
  }

  Future<bool> _fetchServiceId({bool showMessage = true, bool forcePicker = false}) async {
    final token = _activeToken;
    final provider = _otpProvider;
    final providerName = _activeProviderName;

    if (token.isEmpty) {
      if (mounted && showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Vui lòng nhập Token/API key của $providerName trong Cài đặt!')),
        );
      }
      return false;
    }
    setState(() {
      _isLoadingService = true;
    });
    try {
      final serviceList = await OtpService.fetchServices(provider: provider, token: token);

      if (serviceList.isEmpty) {
        if (!mounted) return false;
        if (showMessage) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Danh sách dịch vụ $providerName trống hoặc không tải được!')),
          );
        }
        return false;
      }

      final abbottMatches = serviceList
          .where((item) => item.name.toLowerCase().contains('abbott'))
          .toList();
      // Sắp xếp các server Abbott theo giá tăng dần (rẻ nhất lên đầu)
      abbottMatches.sort((a, b) => a.price.compareTo(b.price));

      if (!forcePicker && abbottMatches.length == 1) {
        final abbott = abbottMatches.first;
        _activeServiceId = abbott.id;
        final name = abbott.displayName;
        final priceStr = abbott.price > 0 ? ' - ${_formatCurrency(abbott.price)} đ' : '';
        final key = provider == OtpProviderType.hupsms ? 'hupsms_service_id' : 'viotp_service_id';
        await AppPreferences.setString(key, abbott.id.toString());
        if (!mounted) return true;
        if (showMessage) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  '[$providerName] Tìm thấy dịch vụ: $name (ID: ${abbott.id}$priceStr)')));
        }
        return true;
      } else {
        if (!mounted) return false;
        _showServicePickerDialog(
          serviceList,
          initialQuery: abbottMatches.isNotEmpty ? 'abbott' : '',
        );
        return true;
      }
    } catch (e) {
      if (!mounted) return false;
      if (showMessage) {
        final err = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Lỗi tải dịch vụ $providerName: $err')));
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingService = false;
        });
      }
    }
  }

  void _showServicePickerDialog(List<OtpServiceItem> services, {String initialQuery = ''}) {
    final providerName = _activeProviderName;
    final provider = _otpProvider;
    showDialog(
      context: context,
      builder: (ctx) {
        String query = initialQuery;
        final searchController = TextEditingController(text: initialQuery);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filtered = services.where((item) {
              final q = query.toLowerCase().trim();
              if (q.isEmpty) return true;
              return item.name.toLowerCase().contains(q) ||
                  (item.server?.toLowerCase().contains(q) ?? false) ||
                  item.id.toString().contains(q);
            }).toList();

            // Nếu tìm 'abbott', sắp xếp giá tăng dần
            if (query.toLowerCase().contains('abbott')) {
              filtered.sort((a, b) => a.price.compareTo(b.price));
            }

            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              title: Row(
                children: [
                  const Icon(Icons.dns_rounded, color: Color(0xFF5EEAD4), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Chọn Server / Dịch vụ $providerName',
                        style: const TextStyle(color: Colors.white, fontSize: 15)),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                height: 480,
                child: Column(
                  children: [
                    TextField(
                      controller: searchController,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, size: 20),
                        suffixIcon: query.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  searchController.clear();
                                  setDialogState(() => query = '');
                                },
                              )
                            : null,
                        hintText: 'Tìm dịch vụ / server (vd: abbott, 247, 2, 3)...',
                        isDense: true,
                      ),
                      onChanged: (val) => setDialogState(() => query = val),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text('Không tìm thấy dịch vụ nào phù hợp',
                                  style: TextStyle(color: Colors.white54)),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1, color: Colors.white10),
                              itemBuilder: (context, i) {
                                final s = filtered[i];
                                final price = s.price > 0 ? '${_formatCurrency(s.price)} đ' : '';
                                final isSelected = s.id == _activeServiceId;
                                final isCheapest = i == 0 &&
                                    query.toLowerCase().contains('abbott') &&
                                    filtered.length > 1;

                                return ListTile(
                                  dense: true,
                                  selected: isSelected,
                                  selectedTileColor: const Color(0xFF5EEAD4).withValues(alpha: 0.1),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          s.displayName,
                                          style: TextStyle(
                                            color: isSelected ? const Color(0xFF5EEAD4) : Colors.white,
                                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      if (isCheapest)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
                                          ),
                                          child: const Text('RẺ NHẤT',
                                              style: TextStyle(
                                                  color: Colors.amber,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.bold)),
                                        ),
                                    ],
                                  ),
                                  subtitle: Row(
                                    children: [
                                      Text('ID: ${s.id}',
                                          style: const TextStyle(
                                              color: Colors.white54, fontSize: 11)),
                                      if (price.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Text('Giá: $price',
                                            style: const TextStyle(
                                                color: Color(0xFF5EEAD4),
                                                fontWeight: FontWeight.bold,
                                                fontSize: 11)),
                                      ],
                                      if (s.server != null && s.server!.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Text('(${s.server})',
                                            style: const TextStyle(
                                                color: Color(0xFFF0ABFC), fontSize: 11)),
                                      ],
                                    ],
                                  ),
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle_rounded,
                                          color: Color(0xFF5EEAD4), size: 20)
                                      : const Icon(Icons.chevron_right,
                                          color: Colors.white38, size: 18),
                                  onTap: () {
                                    setState(() {
                                      _activeServiceId = s.id;
                                    });
                                    final key = provider == OtpProviderType.hupsms
                                        ? 'hupsms_service_id'
                                        : 'viotp_service_id';
                                    AppPreferences.setString(key, s.id.toString());
                                    Navigator.pop(ctx);
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(SnackBar(
                                            content: Text(
                                                '[$providerName] Đã chọn: ${s.displayName} (ID: ${s.id}${price.isNotEmpty ? ' - $price' : ''})')));
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Đóng'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _getPhoneNumber() async {
    final token = _activeToken;
    final provider = _otpProvider;
    final providerName = _activeProviderName;

    if (token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Vui lòng nhập Token/API key của $providerName trong Cài đặt!')),
      );
      return;
    }

    if (_activeServiceId == null) {
      final ok = await _fetchServiceId();
      if (!ok || _activeServiceId == null) return;
    }

    _cancelOtpTimer();

    setState(() {
      _isGettingPhone = true;
      _currentPhoneNumber = '';
      _currentRequestId = '';
      _currentOtp = '';
      _isGettingOtp = false;
      _otpStatusText = '';
    });

    try {
      final result = await OtpService.rentPhone(
        provider: provider,
        token: token,
        serviceId: _activeServiceId!,
      );

      setState(() {
        _currentPhoneNumber = result.phone;
        _currentRequestId = result.orderId;
        if (result.balance != null) {
          final formatted = '${_formatCurrency(result.balance!)} đ';
          if (provider == OtpProviderType.hupsms) {
            _hupsmsBalance = formatted;
          } else {
            _viotpBalance = formatted;
          }
        }
      });
      Clipboard.setData(ClipboardData(text: _currentPhoneNumber));
      if (_isWebviewAvailable && !_isAutoRunning) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '[$providerName] Đã thuê số $_currentPhoneNumber — đang tự điền SĐT & gửi mã...')));
        await _fillPhoneInWeb();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '[$providerName] Đã thuê số: $_currentPhoneNumber và copy vào bộ nhớ tạm!')));
      }
    } catch (e) {
      final err = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Lỗi thuê số ($providerName): $err')));
    } finally {
      if (mounted) {
        setState(() {
          _isGettingPhone = false;
        });
      }
    }
  }

  Future<void> _getOtp() async {
    if (_currentRequestId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Chưa có số điện thoại nào đang thuê!')));
      return;
    }

    final token = _activeToken;
    final provider = _otpProvider;
    final providerName = _activeProviderName;

    if (token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Vui lòng nhập Token/API key của $providerName trong Cài đặt!')),
      );
      return;
    }

    _cancelOtpTimer();

    final expireAt =
        DateTime.now().add(Duration(seconds: _otpTimeoutSeconds));

    setState(() {
      _isGettingOtp = true;
      _currentOtp = '';
      _otpStatusText = 'Đang chờ OTP ($providerName)... ${_otpTimeoutSeconds}s';
    });

    // 1. Timer chạy trên UI isolate: đếm đúng từng giây theo DateTime thật
    _otpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final remaining = expireAt.difference(DateTime.now()).inSeconds;
      if (remaining <= 0) {
        timer.cancel();
        if (_isGettingOtp) {
          setState(() {
            _isGettingOtp = false;
            _otpStatusText = 'Hết thời gian chờ OTP';
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  'Không lấy được mã OTP sau $_otpTimeoutSeconds giây.')));
        }
      } else {
        setState(() {
          _otpStatusText = 'Đang chờ OTP... còn ${remaining}s';
        });
      }
    });

    // 2. Polling API song song
    try {
      while (_isGettingOtp && DateTime.now().isBefore(expireAt)) {
        if (!mounted) break;

        try {
          final result = await OtpService.checkOtp(
            provider: provider,
            token: token,
            orderId: _currentRequestId,
          );

          if (!mounted || !_isGettingOtp) break;

          if (result.status == OtpCheckStatus.success && result.otp != null && result.otp!.isNotEmpty) {
            _cancelOtpTimer();
            if (mounted) {
              setState(() {
                _isGettingOtp = false;
                _currentOtp = result.otp!;
                _otpStatusText = 'Đã có OTP: ${result.otp}';
              });
              Clipboard.setData(ClipboardData(text: result.otp!));
              await _fillOtpInWeb();
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Đã nhận, copy và tự điền OTP (${result.otp})!')));
            }
            return;
          } else if (result.status == OtpCheckStatus.expired || result.status == OtpCheckStatus.cancelled) {
            _cancelOtpTimer();
            if (mounted) {
              setState(() {
                _isGettingOtp = false;
                _otpStatusText = result.status == OtpCheckStatus.cancelled
                    ? 'Phiên đã bị hủy'
                    : 'Phiên hết hạn/hoàn tiền';
              });
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Phiên $providerName đã kết thúc hoặc hoàn tiền!')));
            }
            return;
          } else if (result.status == OtpCheckStatus.error && result.error != null) {
            debugPrint('Lỗi tạm thời khi poll OTP ($providerName): ${result.error}');
          }
        } catch (e) {
          debugPrint('Lỗi kết nối khi poll OTP ($providerName): $e');
        }

        // Chờ 2.5 giây giữa mỗi lần check
        await Future.delayed(const Duration(milliseconds: 2500));
      }
    } catch (e) {
      _cancelOtpTimer();
      if (mounted) {
        setState(() {
          _isGettingOtp = false;
          _otpStatusText = 'Lỗi kết nối';
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Lỗi kết nối: $e')));
      }
    } finally {
      if (mounted && _isGettingOtp && DateTime.now().isAfter(expireAt)) {
        _cancelOtpTimer();
        setState(() {
          _isGettingOtp = false;
          _otpStatusText = 'Không lấy được OTP sau ${_otpTimeoutSeconds}s';
        });
      }
    }
  }

  Future<void> _fillWebFields(Map<String, String> data) async {
    if (!_isWebviewAvailable) return;
    final payload = jsonEncode(data);
    await _runScriptInWeb('''
      (function() {
        const data = $payload;
        const norm = (s) => (s || '').toString().toLowerCase()
          .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
          .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
        const inputs = Array.from(document.querySelectorAll('input, textarea'));
        function labelOf(el) {
          let txt = (el.placeholder || '') + ' ' + (el.name || '') + ' ' + (el.id || '');
          if (el.id) {
            const label = document.querySelector('label[for="' + el.id + '"]');
            if (label) txt += ' ' + (label.innerText || '');
          }
          const field = el.closest('.el-form-item, .form-group, [class*="form-item"], [class*="input-group"]');
          if (field) {
            const label = field.querySelector('label, .el-form-item__label');
            if (label) txt += ' ' + (label.innerText || '');
          }
          return norm(txt);
        }
        function exactLabelOf(el) {
          let txt = '';
          if (el.id) {
            const label = document.querySelector('label[for="' + el.id + '"]');
            if (label) txt += ' ' + (label.innerText || '');
          }
          const field = el.closest('.el-form-item, .form-group, [class*="form-item"], [class*="input-group"]');
          if (field) {
            const label = field.querySelector('label, .el-form-item__label');
            if (label) txt += ' ' + (label.innerText || '');
          }
          return norm(txt);
        }
        function isOtpInput(el) {
          if (!el) return false;
          const lbl = exactLabelOf(el);
          const ac = (el.getAttribute('autocomplete') || '').toLowerCase();
          const maxLen = el.getAttribute('maxlength') || '';
          const im = (el.getAttribute('inputmode') || '').toLowerCase();
          if (ac === 'one-time-code') return true;
          if (el.closest('.el-input.code, .code')) return true;
          if (maxLen === '6' && (el.type === 'tel' || im === 'numeric')) return true;
          if (lbl === 'ma' || lbl.includes('ma otp') || lbl.includes('otp') || lbl.includes('ma xac thuc')) return true;
          return false;
        }
        function isPhoneInput(el) {
          if (!el || isOtpInput(el)) return false;
          const lbl = exactLabelOf(el);
          const minLen = el.getAttribute('minlength') || '';
          const maxLen = el.getAttribute('maxlength') || '';
          if (lbl === 'sdt' || lbl.includes('so dien thoai') || lbl.includes('dien thoai') || lbl.includes('phone')) return true;
          if (minLen === '9' && maxLen === '10') return true;
          if (el.closest('.el-input.inputCss, .inputCss') && maxLen === '10') return true;
          return false;
        }
        function setVal(el, val) {
          if (!el || val == null || val === '') return false;
          const proto = el instanceof HTMLTextAreaElement
            ? window.HTMLTextAreaElement.prototype
            : window.HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
          if (setter) setter.call(el, val); else el.value = val;
          el.focus();
          el.dispatchEvent(new Event('input', {bubbles: true}));
          el.dispatchEvent(new Event('change', {bubbles: true}));
          el.blur();
          return true;
        }
        function fillBy(keys, val, fallbackSelector, excludedKeys) {
          let el = inputs.find(i => {
            const label = labelOf(i);
            return keys.some(k => label.includes(k)) &&
              !(excludedKeys || []).some(k => label.includes(k));
          });
          if (!el && fallbackSelector) el = document.querySelector(fallbackSelector);
          return setVal(el, val);
        }
        if (data.phone) {
          let phoneEl = inputs.find(i => i.offsetParent !== null && isPhoneInput(i))
            || document.querySelector('input[minlength="9"][maxlength="10"], .inputCss input.el-input__inner, input[maxlength="10"]:not([autocomplete="one-time-code"])');
          setVal(phoneEl, data.phone);
        }
        if (data.otp) {
          let otpEl = document.querySelector('input[autocomplete="one-time-code"], .el-input.code input.el-input__inner, input[maxlength="6"][inputmode="numeric"], input[maxlength="6"][type="tel"]')
            || inputs.find(i => i.offsetParent !== null && isOtpInput(i));
          setVal(otpEl, data.otp);
        }
        fillBy(['ho va ten', 'ho ten', 'name'], data.name);
        fillBy(['benh vien', 'hospital'], data.hospital);
        fillBy(['phong ban', 'khoa', 'department'], data.department);
        fillBy(['phong ban(khac)', 'phong ban (khac)', 'phong ban khac', 'khoa khac'], data.otherDepartment);
        fillBy(['chuc danh', 'title'], data.role);
        fillBy(['vai tro', 'role'], data.attendeeRole);
      })();
    ''');
  }

  Future<void> _fillPhoneInWeb() async {
    if (!_isWebviewAvailable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('WebView chưa sẵn sàng!')),
      );
      return;
    }
    await _fillWebFields({'phone': _currentPhoneNumber});
    await Future.delayed(const Duration(milliseconds: 500));
    final clicked = await _runScriptReturningResult('''
      (function() {
        const norm = (s) => (s || '').toString().toLowerCase()
          .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
          .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
        const btnCode = document.querySelector('button.btn-code');
        if (btnCode && !btnCode.disabled && btnCode.getAttribute('aria-disabled') !== 'true' && btnCode.offsetParent !== null) {
          btnCode.click();
          return true;
        }
        const buttons = Array.from(document.querySelectorAll('button, a, input[type="button"]'));
        const btn = buttons.find(b => {
          if (b.disabled || b.getAttribute('aria-disabled') === 'true' || b.offsetParent === null) return false;
          const txt = norm(b.innerText || b.value || '');
          return txt.includes('gui ma') || txt.includes('lay ma') ||
            txt.includes('nhan ma') || txt.includes('send code');
        });
        if (!btn) return false;
        btn.click();
        return true;
      })();
    ''');

    if (!mounted) return;
    final isClicked = clicked == true || clicked == 'true' || clicked == 1;
    if (!isClicked) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Đã điền SĐT nhưng chưa tìm thấy nút Gửi mã!')));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Đã điền SĐT, bấm Gửi mã và tự động chờ OTP!')));
    if (!_isGettingOtp) await _getOtp();
  }

  Future<void> _fillOtpInWeb() async {
    await _fillWebFields({'otp': _currentOtp});
  }

  Future<void> _fillCurrentPersonInWeb({bool silent = false}) async {
    if (_people.isEmpty) return;
    final p = _people[_currentPersonIndex];
    final hospitalToFill =
        (p['hospital'] != null && p['hospital']!.trim().isNotEmpty)
            ? p['hospital']!.trim()
            : _selectedHospital;

    final payload = jsonEncode({
      'person': {
        'name': p['name'] ?? '',
        'department': p['department'] ?? '',
        'otherDepartment': p['otherDepartment'] ?? '',
        'role': p['role'] ?? '',
        'attendeeRole': 'Nguoi tham du',
        'hospital': hospitalToFill,
      },
      'enabled': _fillEnabled,
      'delays': _fillDelayMs,
    });

    if (!_isWebviewAvailable) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WebView chưa sẵn sàng!')),
        );
      }
      return;
    }
    await _runScriptInWeb('''
      window.__abbottFillState = { done: false, ok: false, error: '' };
      (async function() {
        try {
        const settings = $payload;
        const data = settings.person;
        const enabled = settings.enabled;
        const delays = settings.delays;
        const stepDelay = key => Math.max(0, Math.min(10000, Number(delays[key]) || 0));
        const norm = (s) => (s || '').toString().toLowerCase()
          .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
          .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
        const inputs = Array.from(document.querySelectorAll('input, textarea'));
        
        function labelOf(el) {
          let txt = '';
          if (el.id) {
            const label = document.querySelector('label[for="' + el.id + '"]');
            if (label) txt += ' ' + label.innerText;
          }
          let pNode = el;
          for (let i = 0; i < 4 && pNode; i++, pNode = pNode.parentElement) {
            txt += ' ' + (pNode.innerText || '');
          }
          txt += ' ' + (el.placeholder || '') + ' ' + (el.name || '') + ' ' + (el.id || '') + ' ' + (el.getAttribute('aria-label') || '');
          return norm(txt);
        }
        
        function setVal(el, val) {
          if (!el || val == null || val === '') return false;
          try {
            const proto = el instanceof HTMLTextAreaElement ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
            if (setter) {
              setter.call(el, val);
            } else {
              el.value = val;
            }
          } catch (_) {
            el.value = val;
          }
          el.focus();
          el.dispatchEvent(new Event('input', {bubbles: true}));
          el.dispatchEvent(new Event('change', {bubbles: true}));
          return true;
        }

        const delay = ms => new Promise(r => setTimeout(r, ms));

        // 1. Fill Name
        if (enabled.name) {
          const freshInputs = Array.from(document.querySelectorAll('input, textarea'));
          const nameInput = freshInputs.find(i => ['ho va ten', 'ho ten', 'name'].some(k => labelOf(i).includes(k)));
          if (nameInput) {
            setVal(nameInput, data.name);
            await delay(stepDelay('name'));
          }
        }

        // Helper to fill Element UI dropdown. fallbackIndex follows the form order:
        // Vai trò, Bệnh viện, Phòng ban/Khoa, Chức danh.
        async function fillDropdown(keywords, targetVal, fallbackIndex, waitMs, excludedKeywords = []) {
          if (!targetVal) return false;

          const selectInputs = Array.from(
            document.querySelectorAll('.el-select input, input[role="combobox"]')
          ).filter((el, index, all) => all.indexOf(el) === index);
          function dropdownLabel(el) {
            const field = el.closest('.el-form-item, .form-group, [class*="form-item"]');
            let txt = field ? field.innerText : '';
            if (field) {
              const label = field.querySelector('label, .el-form-item__label');
              if (label) txt += ' ' + label.innerText;
            }
            txt += ' ' + (el.placeholder || '') + ' ' + (el.name || '') + ' ' + (el.id || '');
            return norm(txt);
          }
          const input = selectInputs.find(el => {
            const lbl = dropdownLabel(el);
            return keywords.some(k => lbl.includes(k)) &&
                   !excludedKeywords.some(ex => lbl.includes(ex));
          }) || selectInputs[fallbackIndex];
          if (!input) return false;

          const wasReadOnly = input.readOnly;
          input.readOnly = true;
          input.scrollIntoView({block: 'center'});
          input.click();
          await delay(waitMs);

          let options = Array.from(document.querySelectorAll(
            '.el-select-dropdown__item, [role="option"]'
          )).filter(o => o.offsetParent !== null && !o.classList.contains('is-disabled'));
          const target = norm(targetVal);
          let bestOption = options.find(o => norm(o.innerText) === target) ||
            options.find(o => norm(o.innerText).includes(target) || target.includes(norm(o.innerText)));

          if (!bestOption) {
            const setter = Object.getOwnPropertyDescriptor(
              window.HTMLInputElement.prototype, 'value'
            ).set;
            setter.call(input, targetVal);
            input.dispatchEvent(new Event('input', {bubbles: true}));
            await delay(Math.max(1200, waitMs));
            options = Array.from(document.querySelectorAll(
              '.el-select-dropdown__item, [role="option"]'
            )).filter(o => o.offsetParent !== null && !o.classList.contains('is-disabled'));
            bestOption = options.find(o => norm(o.innerText) === target) ||
              options.find(o => norm(o.innerText).includes(target) || target.includes(norm(o.innerText)));
          }

          if (!bestOption) {
            input.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
            input.blur();
            input.readOnly = wasReadOnly;
            return false;
          }
          bestOption.click();
          await delay(waitMs);
          input.blur();
          input.readOnly = wasReadOnly;
          return true;
        }

        if (enabled.attendeeRole) {
          await fillDropdown(['vai tro', 'role'], data.attendeeRole, 0, stepDelay('attendeeRole'));
        }
        if (enabled.hospital) {
          await fillDropdown(['benh vien', 'hospital'], data.hospital, 1, stepDelay('hospital'));
        }
        if (enabled.department) {
          const deptVal = (data.department || '').trim();
          await fillDropdown(['phong ban', 'khoa', 'department'], deptVal, 2, stepDelay('department'), ['khac', 'other']);

          // If department is 'Khac' (or contains 'khac') or otherDepartment has value:
          if (norm(deptVal) === 'khac' || norm(deptVal).includes('khac') || data.otherDepartment) {
            await delay(Math.max(300, Math.floor(stepDelay('department') / 2)));

            let otherInput = null;
            for (let attempt = 0; attempt < 8; attempt++) {
              const freshInputs = Array.from(document.querySelectorAll('input, textarea'));
              otherInput = freshInputs.find(i => {
                if (i.closest('.el-select') || i.getAttribute('role') === 'combobox' || i.readOnly) return false;
                const lbl = labelOf(i);
                return (
                  lbl.includes('phong ban(khac)') ||
                  lbl.includes('phong ban (khac)') ||
                  lbl.includes('phong ban khac') ||
                  (lbl.includes('phong ban') && lbl.includes('khac')) ||
                  (lbl.includes('khoa') && lbl.includes('khac')) ||
                  (lbl.includes('department') && lbl.includes('other'))
                ) && !['vai tro', 'benh vien', 'chuc danh'].some(k => lbl.includes(k));
              });
              if (otherInput) break;
              await delay(150);
            }

            const otherVal = (data.otherDepartment || '').trim() ||
                             (norm(deptVal) !== 'khac' ? deptVal : '');
            if (otherInput && otherVal) {
              setVal(otherInput, otherVal);
              await delay(stepDelay('department'));
            }
          }
        }
        if (enabled.role) {
          await fillDropdown(['chuc danh', 'title'], data.role, 3, stepDelay('role'));
        }

        // Tick checkbox "Đồng ý"
        if (enabled.agreement) {
          const checkboxes = Array.from(document.querySelectorAll('input[type="checkbox"]'));
          const agreeCheckbox = checkboxes.find(c => {
             let pNode = c.parentElement;
             let txt = '';
             for(let i=0; i<3 && pNode; i++, pNode = pNode.parentElement) {
                txt += ' ' + (pNode.innerText || '');
             }
             return norm(txt).includes('dong y') || norm(txt).includes('chap nhan');
          });
          if (agreeCheckbox && !agreeCheckbox.checked) {
             agreeCheckbox.click();
             await delay(stepDelay('agreement'));
          }
        }
        window.__abbottFillState = { done: true, ok: true, error: '' };
        } catch (err) {
          window.__abbottFillState = { done: true, ok: false, error: String(err) };
        }
      })();
    ''');

    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Đang điền thông tin tuần tự. Vui lòng đợi và kiểm tra...')));
    }
  }

  Future<bool> _submitFormInWeb({bool silent = false}) async {
    if (!_isWebviewAvailable) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WebView chưa sẵn sàng!')),
        );
      }
      return false;
    }
    final res = await _runScriptReturningResult('''
      (function() {
        const norm = (s) => (s || '').toString().toLowerCase()
          .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
          .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
        const buttons = Array.from(document.querySelectorAll('button, input[type="submit"], input[type="button"], a'));
        
        const submitKeywords = ['gui', 'xac nhan', 'submit', 'dang ky', 'gui dang ky', 'hoan tat'];
        
        let foundBtn = null;
        for (const btn of buttons) {
          if (btn.disabled || btn.offsetParent === null) continue;
          const txt = norm(btn.innerText || btn.value || '');
          if (txt.includes('gui ma')) continue;
          if (submitKeywords.some(k => txt === k || (txt.length < 25 && txt.includes(k)))) {
            foundBtn = btn;
            break;
          }
        }
        
        if (foundBtn) {
          foundBtn.focus();
          foundBtn.click();
          return true;
        }

        const form = document.querySelector('form');
        if (form) {
          form.submit();
          return true;
        }
        return false;
      })();
    ''');
    final clicked = res == true || res == 'true' || res == 1;
    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(clicked
              ? 'Đã gửi form! Đang chờ báo thành công để mở lại link ban đầu...'
              : 'Chưa tìm thấy nút gửi form trên web!')));
      if (clicked && !_isAutoRunning) {
        final ok = await _waitForSubmitSuccess(timeoutMs: 10000);
        if (ok && mounted && !_isAutoRunning) {
          await Future.delayed(const Duration(milliseconds: 1000));
          await _reloadOriginalEventUrl(showNotice: true);
        }
      }
    }
    return clicked;
  }

  void _copy(String text, String label) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Đã copy $label!')));
  }

  void _applyHospitalToAll([String? hospital]) {
    final target = hospital ?? _selectedHospital;
    if (_people.isEmpty) return;
    setState(() {
      _selectedHospital = target;
      for (var p in _people) {
        p['hospital'] = target;
      }
    });
    _savePreferences();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã gán "$target" cho tất cả ${_people.length} người!'),
      ),
    );
  }

  // ==================== AUTO-PILOT ENGINE ====================

  Future<void> _openAutoRunDialog() async {
    if (_isAutoRunning) return;
    if (_people.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Vui lòng nhập danh sách người tham gia trước!')),
      );
      return;
    }
    if (_urlController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Vui lòng dán đường link sự kiện Abbott trước!')),
      );
      return;
    }
    if (_activeToken.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Vui lòng nhập Token/API key của $_activeProviderName trong Cài đặt!')),
      );
      return;
    }
    if (!_isWebviewAvailable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('WebView chưa sẵn sàng!')),
      );
      return;
    }

    final config = await showDialog<AutoRunConfig>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AutoRunSetupDialog(
        provider: _otpProvider,
        token: _activeToken,
        currentServiceId: _activeServiceId,
        totalPeople: _people.length,
        currentPersonIndex: _currentPersonIndex,
        currentUrl: _originalEventUrl.trim().isNotEmpty
            ? _originalEventUrl.trim()
            : _urlController.text.trim(),
        initialSaveFolder: _screenshotSaveFolder,
      ),
    );

    if (config != null && mounted) {
      _screenshotSaveFolder = config.saveFolder;
      await _savePreferences();
      _runAutoPilot(config);
    }
  }

  Future<void> _waitIfAutoPaused() async {
    while (_isAutoPaused && !_autoStopRequested && mounted) {
      await Future.delayed(const Duration(milliseconds: 250));
    }
  }

  void _setAutoStatus(String text) {
    if (!mounted) return;
    setState(() {
      _autoStatusText = text;
    });
  }

  Future<String> _detectWebPageType() async {
    try {
      final raw = await _runScriptReturningResult('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const bodyTxt = norm(document.body ? document.body.innerText : '');
          const selects = document.querySelectorAll('.el-select input, input[role="combobox"]');
          const inputs = Array.from(document.querySelectorAll('input, textarea')).filter(i => i.offsetParent !== null);
          const hasFormKeywords = (bodyTxt.includes('vai tro') && bodyTxt.includes('benh vien')) ||
            (bodyTxt.includes('phong ban') && bodyTxt.includes('chuc danh')) ||
            selects.length >= 2;
          if (hasFormKeywords) return 'FORM_PAGE';

          const hasPhone = inputs.some(i => {
            const p = norm((i.placeholder || '') + ' ' + (i.name || '') + ' ' + (i.closest('.el-form-item')?.innerText || ''));
            return i.type === 'tel' || p.includes('sdt') || p.includes('dien thoai') || p.includes('phone');
          });
          const hasSendBtn = Array.from(document.querySelectorAll('button, a')).some(b => {
            if (b.offsetParent === null) return false;
            const t = norm(b.innerText || '');
            return t.includes('gui ma') || t.includes('xac thuc') || t.includes('nhan ma');
          });
          if (hasPhone || hasSendBtn) return 'PHONE_PAGE';

          if (bodyTxt.includes('chuc mung') || bodyTxt.includes('thanh cong') ||
              bodyTxt.includes('cam on') || bodyTxt.includes('hoan tat') ||
              bodyTxt.includes('da dang ky') || bodyTxt.includes('success')) {
            return 'SUCCESS_PAGE';
          }
          return 'UNKNOWN';
        })();
      ''');
      final str = (raw ?? 'UNKNOWN').toString().replaceAll('"', '').trim();
      return str;
    } catch (_) {
      return 'UNKNOWN';
    }
  }

  Future<String> _waitForPageType(List<String> expected,
      {int timeoutMs = 15000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline) && !_autoStopRequested && mounted) {
      final type = await _detectWebPageType();
      if (expected.contains(type)) return type;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return 'TIMEOUT';
  }

  Future<bool> _autoClickSendCodeButton() async {
    try {
      final clicked = await _runScriptReturningResult('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const btnCode = document.querySelector('button.btn-code');
          if (btnCode && !btnCode.disabled && btnCode.getAttribute('aria-disabled') !== 'true' && btnCode.offsetParent !== null) {
            btnCode.click();
            return true;
          }
          const buttons = Array.from(document.querySelectorAll('button, a, div[role="button"], input[type="button"]'));
          const btn = buttons.find(b => {
            if (b.disabled || b.getAttribute('aria-disabled') === 'true' || b.offsetParent === null) return false;
            const txt = norm(b.innerText || b.value || '');
            return txt.includes('gui ma') || txt.includes('lay ma') ||
              txt.includes('nhan ma') || txt.includes('nhan otp') ||
              txt.includes('send code');
          });
          if (!btn) return false;
          btn.click();
          return true;
        })();
      ''');
      return clicked == true || clicked == 'true' || clicked == 1;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _autoClickVerifyButton() async {
    try {
      final clicked = await _runScriptReturningResult('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const blueBtn = document.querySelector('button.blue-btn');
          if (blueBtn && !blueBtn.disabled && blueBtn.getAttribute('aria-disabled') !== 'true' && blueBtn.offsetParent !== null && norm(blueBtn.innerText || '').includes('xac thuc')) {
            blueBtn.click();
            return true;
          }
          const buttons = Array.from(document.querySelectorAll('button, a, div[role="button"], input[type="button"], input[type="submit"]'));
          const btn = buttons.find(b => {
            if (b.disabled || b.getAttribute('aria-disabled') === 'true' || b.offsetParent === null) return false;
            const txt = norm(b.innerText || b.value || '');
            return txt === 'xac thuc' || txt.includes('xac thuc') ||
              txt === 'tiep tuc' || txt === 'dang nhap' || txt === 'xac nhan';
          });
          if (!btn) return false;
          btn.click();
          return true;
        })();
      ''');
      return clicked == true || clicked == 'true' || clicked == 1;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _waitForFillCompletion({int timeoutMs = 25000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline) && !_autoStopRequested && mounted) {
      try {
        final raw = await _runScriptReturningResult(
            'JSON.stringify(window.__abbottFillState || {done: false})');
        if (raw != null) {
          var s = raw.toString().trim();
          if (s.startsWith('"') && s.endsWith('"')) {
            s = jsonDecode(s).toString();
          }
          final map = jsonDecode(s);
          if (map is Map && map['done'] == true) {
            return map['ok'] == true;
          }
        }
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<bool> _waitForSubmitSuccess({int timeoutMs = 12000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline) && !_autoStopRequested && mounted) {
      final type = await _detectWebPageType();
      if (type == 'SUCCESS_PAGE' || type == 'PHONE_PAGE') {
        return true;
      }
      // Kiểm tra thêm alert / toast thông báo thành công của Element UI
      try {
        final hasToast = await _runScriptReturningResult('''
          (function() {
            const norm = (s) => (s || '').toString().toLowerCase()
              .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
              .replace(/đ/g, 'd').trim();
            const msgs = Array.from(document.querySelectorAll('.el-message, .el-message-box, .van-toast, .toast, [role="alert"]'));
            return msgs.some(m => {
              const t = norm(m.innerText || '');
              return t.includes('thanh cong') || t.includes('cam on') || t.includes('hoan tat') || t.includes('success');
            });
          })();
        ''');
        if (hasToast == true || hasToast == 'true' || hasToast == 1) {
          return true;
        }
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  Future<String?> _captureWebViewScreenshot({
    required String saveFolder,
    required String eventLabel,
    required int personIndex,
    required String personName,
  }) async {
    try {
      final idxStr = (personIndex + 1).toString().padLeft(2, '0');
      final safeEvent = AutoPilotUtils.sanitizeFileName(eventLabel);
      final safeName = AutoPilotUtils.sanitizeFileName(personName);
      final fileName = '${safeEvent}_${idxStr}_$safeName.png';

      final boundary = _webViewRepaintKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return null;

      await WidgetsBinding.instance.endOfFrame;
      await Future.delayed(const Duration(milliseconds: 200));

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) return null;

      final bytes = byteData.buffer.asUint8List();

      if (Platform.isAndroid && saveFolder.startsWith('content://')) {
        return await AutoPilotUtils.saveBytesToAndroidTree(
          treeUri: saveFolder,
          fileName: fileName,
          mimeType: 'image/png',
          bytes: bytes,
        );
      }

      final dir = Directory(saveFolder);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final fullPath = '${dir.path}${Platform.pathSeparator}$fileName';
      final file = File(fullPath);
      await file.writeAsBytes(bytes, flush: true);
      return fullPath;
    } catch (e) {
      debugPrint('Error capturing screenshot: $e');
      return null;
    }
  }

  Future<void> _navigateToBaseUrl(String baseUrl) async {
    Uri uri = Uri.parse(baseUrl);
    if (!uri.hasScheme) {
      uri = Uri.parse('https://$baseUrl');
    }
    if (Platform.isWindows) {
      await _windowsWebviewController?.loadUrl(uri.toString());
    } else {
      await _webViewController?.loadRequest(uri);
    }
  }

  Future<bool> _clickAbbottBackIcon() async {
    try {
      final res = await _runScriptReturningResult('''
        (function() {
          const back = document.querySelector('.backIcon, .logo-item .backIcon, [class*="backIcon"]');
          if (back && back.offsetParent !== null) {
            back.click();
            return true;
          }
          return false;
        })();
      ''');
      return res == true || res == 'true' || res == 1;
    } catch (_) {
      return false;
    }
  }

  Future<void> _clearWebSession() async {
    try {
      await _runScriptInWeb('''
        (function() {
          try { localStorage.clear(); } catch (_) {}
          try { sessionStorage.clear(); } catch (_) {}
          try {
            document.cookie.split(';').forEach(function(c) {
              document.cookie = c.replace(/^ +/, '').replace(/=.*/, '=;expires=' + new Date(0).toUTCString() + ';path=/');
            });
          } catch (_) {}
        })();
      ''');
      if (Platform.isWindows) {
        await _windowsWebviewController?.clearCookies();
      } else {
        await WebViewCookieManager().clearCookies();
      }
    } catch (_) {}
  }

  /// Reset trang Abbott về màn hình nhập SĐT:
  /// 1. Bấm nút `<` (.backIcon) nếu đang ở trang Thành công / Form.
  /// 2. Xóa session/localStorage/cookie và tải lại link sự kiện ban đầu nếu vẫn chưa về trang SĐT.
  Future<void> _resetToPhonePage(String baseUrl) async {
    final clickedBack = await _clickAbbottBackIcon();
    if (clickedBack) {
      await Future.delayed(const Duration(milliseconds: 800));
      final t = await _detectWebPageType();
      if (t == 'PHONE_PAGE') return;
    }

    await _clearWebSession();
    await _navigateToBaseUrl(baseUrl);
    await Future.delayed(const Duration(milliseconds: 1200));

    final t2 = await _detectWebPageType();
    if (t2 != 'PHONE_PAGE') {
      final clickedAgain = await _clickAbbottBackIcon();
      if (clickedAgain) {
        await Future.delayed(const Duration(milliseconds: 800));
      }
    }
  }

  Future<void> _runAutoPilot(AutoRunConfig config) async {
    final baseUrl = _originalEventUrl.trim().isNotEmpty
        ? _originalEventUrl.trim()
        : _urlController.text.trim();
    final provider = _otpProvider;
    final token = _activeToken;
    final startIdx = config.startFromCurrent ? _currentPersonIndex : 0;
    final totalToRun = _people.length - startIdx;
    final servers = List<OtpServiceItem>.from(config.serverQueue);
    int serverCursor = 0;

    _cancelOtpTimer();

    setState(() {
      _isAutoRunning = true;
      _isAutoPaused = false;
      _autoStopRequested = false;
      _isMobilePanelExpanded = false;
      _autoDoneCount = 0;
      _autoTotalCount = totalToRun;
      _autoTotalSpent = 0;
      _autoActiveServerLabel = servers.isNotEmpty
          ? '${servers.first.displayName} (${AutoPilotUtils.formatCurrency(servers.first.price)}đ)'
          : '';
      _autoStatusText = 'Khởi động chế độ tự động...';
    });

    final logs = <AutoRunPersonLog>[];

    try {
      // Kiểm tra nếu chạy song song nhiều luồng trên Windows
      if (config.concurrency > 1 && Platform.isWindows) {
        await _runParallelAutoPilot(config, startIdx, totalToRun, servers, logs);
        return;
      }

      for (int i = startIdx; i < _people.length; i++) {
        if (_autoStopRequested || !mounted) break;
        await _waitIfAutoPaused();
        if (_autoStopRequested || !mounted) break;

        final person = _people[i];
        final personName = person['name'] ?? 'Người #${i + 1}';

        setState(() {
          _currentPersonIndex = i;
          _currentPhoneNumber = '';
          _currentRequestId = '';
          _currentOtp = '';
          _otpStatusText = '';
        });

        String rentedPhone = '';
        String receivedOtp = '';
        OtpServiceItem usedServer = servers[serverCursor % servers.length];
        int personCost = 0;
        bool otpVerified = false;
        String failReason = '';

        // Vòng lặp thử thuê số & lấy OTP (tự đổi sang server rẻ tiếp theo nếu lỗi/quá hạn)
        final maxAttempts = config.autoSwitchServer
            ? (servers.length > 3 ? servers.length : 3)
            : 2;

        for (int attempt = 0; attempt < maxAttempts; attempt++) {
          if (_autoStopRequested || !mounted) break;
          await _waitIfAutoPaused();
          if (_autoStopRequested || !mounted) break;

          usedServer = servers[serverCursor % servers.length];
          setState(() {
            _activeServiceId = usedServer.id;
            _autoActiveServerLabel =
                '${usedServer.displayName} (${AutoPilotUtils.formatCurrency(usedServer.price)}đ)';
          });

          // Bước 1: Quay về trang nhập SĐT (bấm < .backIcon + xóa phiên + mở link gốc)
          _setAutoStatus(
              '[${i + 1}/${_people.length}] $personName: Đang mở lại trang nhập SĐT...');
          await _resetToPhonePage(baseUrl);
          final pageType = await _waitForPageType(
            ['PHONE_PAGE', 'FORM_PAGE'],
            timeoutMs: 15000,
          );
          if (_autoStopRequested || !mounted) break;

          if (pageType == 'FORM_PAGE') {
            otpVerified = true;
            break;
          }
          if (pageType != 'PHONE_PAGE') {
            failReason = 'Không tải được trang nhập SĐT';
            continue;
          }

          // Bước 2: Thuê số điện thoại
          _setAutoStatus(
              '[${i + 1}/${_people.length}] $personName: Thuê số (${usedServer.displayName})...');
          OtpRentalResult rental;
          try {
            rental = await OtpService.rentPhone(
              provider: provider,
              token: token,
              serviceId: usedServer.id,
            );
          } catch (e) {
            final err = e.toString().replaceFirst('Exception: ', '');
            failReason = 'Lỗi thuê số (${usedServer.displayName}): $err';
            if (config.autoSwitchServer && servers.length > 1) {
              serverCursor = (serverCursor + 1) % servers.length;
              _setAutoStatus(
                  '[${i + 1}/${_people.length}] $failReason -> Chuyển sang ${servers[serverCursor].displayName}...');
              await Future.delayed(const Duration(milliseconds: 800));
              continue;
            }
            break;
          }

          rentedPhone = rental.phone;
          final orderId = rental.orderId;
          final rentalPrice = (rental.price != null && rental.price! > 0)
              ? rental.price!
              : usedServer.price;

          if (mounted) {
            setState(() {
              _currentPhoneNumber = rentedPhone;
              _currentRequestId = orderId;
              if (rental.balance != null) {
                final formatted = '${_formatCurrency(rental.balance!)} đ';
                if (provider == OtpProviderType.hupsms) {
                  _hupsmsBalance = formatted;
                } else {
                  _viotpBalance = formatted;
                }
              }
            });
          }

          // Bước 3: Điền SĐT và bấm Gửi mã
          _setAutoStatus(
              '[${i + 1}/${_people.length}] $personName: Điền SĐT $rentedPhone & bấm Gửi mã...');
          await _fillWebFields({'phone': rentedPhone});
          await Future.delayed(const Duration(milliseconds: 600));
          final sent = await _autoClickSendCodeButton();
          if (!sent) {
            await OtpService.cancelRental(
                provider: provider, token: token, orderId: orderId);
            failReason = 'Không tìm thấy nút Gửi mã trên web';
            continue;
          }

          // Bước 4: Đợi & Polling OTP theo _otpTimeoutSeconds
          final expireAt =
              DateTime.now().add(Duration(seconds: _otpTimeoutSeconds));
          String? gotOtp;
          bool orderExpired = false;

          while (DateTime.now().isBefore(expireAt) &&
              !_autoStopRequested &&
              mounted) {
            final rem = expireAt.difference(DateTime.now()).inSeconds;
            _setAutoStatus(
                '[${i + 1}/${_people.length}] $personName: Chờ OTP ($rentedPhone) còn ${rem}s [${usedServer.displayName}]');

            try {
              final check = await OtpService.checkOtp(
                provider: provider,
                token: token,
                orderId: orderId,
              );
              if (check.status == OtpCheckStatus.success &&
                  check.otp != null &&
                  check.otp!.isNotEmpty) {
                gotOtp = check.otp!;
                break;
              } else if (check.status == OtpCheckStatus.expired ||
                  check.status == OtpCheckStatus.cancelled) {
                orderExpired = true;
                break;
              }
            } catch (_) {}

            await Future.delayed(const Duration(milliseconds: 2500));
          }

          if (_autoStopRequested || !mounted) {
            if (gotOtp == null) {
              await OtpService.cancelRental(
                  provider: provider, token: token, orderId: orderId);
            }
            break;
          }

          if (gotOtp == null || gotOtp.isEmpty) {
            // Hết hạn OTP -> Hủy đơn hoàn tiền & chuyển sang server rẻ tiếp theo!
            await OtpService.cancelRental(
                provider: provider, token: token, orderId: orderId);
            failReason = orderExpired
                ? 'Đơn OTP hết hạn (${usedServer.displayName})'
                : 'Quá ${_otpTimeoutSeconds}s không có OTP (${usedServer.displayName})';
            if (config.autoSwitchServer && servers.length > 1) {
              serverCursor = (serverCursor + 1) % servers.length;
              _setAutoStatus(
                  '[${i + 1}/${_people.length}] Quá hạn OTP -> Hủy hoàn tiền & đổi sang ${servers[serverCursor].displayName}...');
              await Future.delayed(const Duration(milliseconds: 900));
            }
            continue;
          }

          // Nhận được OTP thành công!
          receivedOtp = gotOtp;
          personCost = rentalPrice;
          if (mounted) {
            setState(() {
              _currentOtp = receivedOtp;
              _autoTotalSpent += personCost;
            });
          }

          // Bước 5: Điền OTP & bấm Xác thực
          _setAutoStatus(
              '[${i + 1}/${_people.length}] $personName: Điền OTP $receivedOtp & bấm Xác thực...');
          await _fillWebFields({'otp': receivedOtp});
          await Future.delayed(const Duration(milliseconds: 600));
          await _autoClickVerifyButton();

          final nextPage =
              await _waitForPageType(['FORM_PAGE'], timeoutMs: 15000);
          if (nextPage == 'FORM_PAGE') {
            otpVerified = true;
            break;
          } else {
            failReason = 'Đã bấm Xác thực OTP ($receivedOtp) nhưng không vào được trang Form';
            break;
          }
        }

        if (_autoStopRequested || !mounted) break;

        if (!otpVerified) {
          logs.add(AutoRunPersonLog(
            index: i,
            name: personName,
            phone: rentedPhone,
            otp: receivedOtp,
            serverName: usedServer.displayName,
            serverId: usedServer.id,
            cost: personCost,
            status: AutoPersonStatus.failed,
            message: failReason.isEmpty ? 'Không xác thực được OTP' : failReason,
            timestamp: DateTime.now(),
          ));
          setState(() {
            _autoDoneCount++;
          });
          continue;
        }

        // Bước 6: Điền thông tin người tham dự & chờ JS điền xong
        _setAutoStatus(
            '[${i + 1}/${_people.length}] $personName: Đang điền thông tin cá nhân...');
        await Future.delayed(const Duration(milliseconds: 600));
        await _fillCurrentPersonInWeb(silent: true);
        await _waitForFillCompletion(timeoutMs: 25000);
        await Future.delayed(const Duration(milliseconds: 800));

        if (_autoStopRequested || !mounted) break;

        // Bước 7: Chụp ảnh màn hình lưu vào thư mục với tên có ngày giờ sự kiện + tên người
        _setAutoStatus(
            '[${i + 1}/${_people.length}] $personName: Đang chụp ảnh lưu vào thư mục...');
        final screenshotPath = await _captureWebViewScreenshot(
          saveFolder: config.saveFolder,
          eventLabel: config.eventLabel,
          personIndex: i,
          personName: personName,
        );

        if (!config.autoSubmit) {
          // Chế độ không tự gửi: tạm dừng để người dùng kiểm tra
          setState(() {
            _isAutoPaused = true;
            _autoStatusText =
                '[${i + 1}/${_people.length}] Đã điền & chụp ảnh. Bấm Tiếp tục sau khi gửi tay!';
          });
          await _waitIfAutoPaused();
          if (_autoStopRequested || !mounted) break;
          logs.add(AutoRunPersonLog(
            index: i,
            name: personName,
            phone: rentedPhone,
            otp: receivedOtp,
            serverName: usedServer.displayName,
            serverId: usedServer.id,
            cost: personCost,
            status: AutoPersonStatus.success,
            message: screenshotPath != null
                ? 'Đã điền & lưu ảnh (Gửi thủ công)'
                : 'Đã điền (Lỗi lưu ảnh)',
            screenshotPath: screenshotPath,
            timestamp: DateTime.now(),
          ));
        } else {
          // Bước 8: Bấm Gửi form & chờ xác nhận thành công
          _setAutoStatus(
              '[${i + 1}/${_people.length}] $personName: Đang bấm Gửi form...');
          final submitted = await _submitFormInWeb(silent: true);
          bool confirmed = false;
          if (submitted) {
            confirmed = await _waitForSubmitSuccess(timeoutMs: 12000);
          }
          logs.add(AutoRunPersonLog(
            index: i,
            name: personName,
            phone: rentedPhone,
            otp: receivedOtp,
            serverName: usedServer.displayName,
            serverId: usedServer.id,
            cost: personCost,
            status: submitted
                ? AutoPersonStatus.success
                : AutoPersonStatus.failed,
            message: !submitted
                ? 'Không tìm thấy nút Gửi trên web'
                : (confirmed
                    ? 'Gửi thành công${screenshotPath != null ? " • Đã lưu ảnh" : ""}'
                    : 'Đã bấm Gửi (chưa thấy thông báo xác nhận)${screenshotPath != null ? " • Đã lưu ảnh" : ""}'),
            screenshotPath: screenshotPath,
            timestamp: DateTime.now(),
          ));
        }

        if (mounted) {
          setState(() {
            _autoDoneCount++;
          });
        }

        // Bấm < và mở lại link ban đầu sau khi gửi xong để chuẩn bị cho người tiếp theo
        _setAutoStatus(
            '[${i + 1}/${_people.length}] Đang bấm < quay về trang nhập SĐT...');
        await _resetToPhonePage(baseUrl);
        await Future.delayed(const Duration(milliseconds: 800));
      }
    } finally {
      for (final w in _parallelWorkers) {
        try {
          await w.controller.dispose();
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _parallelWorkers.clear();
        });
      }
      // Kiểm tra số dư cuối cùng & xuất báo cáo
      int? finalBal;
      try {
        finalBal = await OtpService.fetchBalance(
          provider: provider,
          token: token,
        );
        if (mounted) {
          final formatted = '${_formatCurrency(finalBal)} đ';
          setState(() {
            if (provider == OtpProviderType.hupsms) {
              _hupsmsBalance = formatted;
            } else {
              _viotpBalance = formatted;
            }
          });
        }
      } catch (_) {}

      final csvPath = await AutoPilotUtils.exportReportCsv(
        saveFolder: config.saveFolder,
        eventLabel: config.eventLabel,
        logs: logs,
        initialBalance: config.initialBalance,
        finalBalance: finalBal,
        totalEstimatedSpent: _autoTotalSpent,
      );

      final stoppedEarly = _autoStopRequested;

      if (mounted) {
        setState(() {
          _isAutoRunning = false;
          _isAutoPaused = false;
          _autoStopRequested = false;
          _autoStatusText = '';
        });

        await showDialog(
          context: context,
          builder: (ctx) => AutoRunReportDialog(
            logs: logs,
            initialBalance: config.initialBalance,
            finalBalance: finalBal,
            totalRecordedSpent: _autoTotalSpent,
            saveFolder: config.saveFolder,
            csvReportPath: csvPath,
            wasStoppedEarly: stoppedEarly,
          ),
        );
      }
    }
  }

  Future<void> _runParallelAutoPilot(
    AutoRunConfig config,
    int startIdx,
    int totalToRun,
    List<OtpServiceItem> servers,
    List<AutoRunPersonLog> logs,
  ) async {
    final baseUrl = _originalEventUrl.trim().isNotEmpty
        ? _originalEventUrl.trim()
        : _urlController.text.trim();
    final provider = _otpProvider;
    final token = _activeToken;
    final workerCount =
        config.concurrency.clamp(2, totalToRun.clamp(2, 20)).toInt();

    _setAutoStatus('Đang khởi tạo $workerCount trình duyệt chạy song song...');

    final workers = <_ParallelWorkerSlot>[];
    for (int w = 0; w < workerCount; w++) {
      final ctrl = win_web.WebviewController();
      final slot = _ParallelWorkerSlot(
        id: w,
        controller: ctrl,
        repaintKey: GlobalKey(),
      );
      workers.add(slot);
    }

    if (mounted) {
      setState(() {
        _parallelWorkers
          ..clear()
          ..addAll(workers);
      });
    }

    await Future.wait(workers.map((slot) async {
      try {
        await slot.controller.initialize();
        await slot.controller.addScriptToExecuteOnDocumentCreated('''
          navigator.geolocation.getCurrentPosition = function(success, error, options) {
              success({
                  coords: { latitude: 15.114757, longitude: 108.791015, accuracy: 10 },
                  timestamp: Date.now()
              });
          };
          navigator.geolocation.watchPosition = function(success, error, options) {
              navigator.geolocation.getCurrentPosition(success, error, options);
              return 1;
          };
        ''');
        slot.initialized = true;
      } catch (e) {
        debugPrint('Worker ${slot.id} init error: $e');
      }
    }));

    if (mounted) setState(() {});

    int nextPersonIdx = startIdx;
    int sharedServerCursor = 0;

    Future<void> runWorker(_ParallelWorkerSlot slot) async {
      while (!_autoStopRequested && mounted) {
        await _waitIfAutoPaused();
        if (_autoStopRequested || !mounted) break;

        if (nextPersonIdx >= _people.length) break;
        final i = nextPersonIdx++;
        final person = _people[i];
        final personName = person['name'] ?? 'Người #${i + 1}';

        void updateSlot(String st) {
          slot.personName = personName;
          slot.status = st;
          if (mounted) setState(() {});
        }

        if (!slot.initialized) {
          logs.add(AutoRunPersonLog(
            index: i,
            name: personName,
            phone: '',
            otp: '',
            serverName: '',
            serverId: 0,
            cost: 0,
            status: AutoPersonStatus.failed,
            message: 'Không khởi tạo được WebView luồng #${slot.id + 1}',
            timestamp: DateTime.now(),
          ));
          if (mounted) setState(() => _autoDoneCount++);
          continue;
        }

        String rentedPhone = '';
        String receivedOtp = '';
        OtpServiceItem usedServer = servers[sharedServerCursor % servers.length];
        int personCost = 0;
        bool otpVerified = false;
        String failReason = '';

        final maxAttempts = config.autoSwitchServer
            ? (servers.length > 3 ? servers.length : 3)
            : 2;

        for (int attempt = 0; attempt < maxAttempts; attempt++) {
          if (_autoStopRequested || !mounted) break;
          await _waitIfAutoPaused();
          if (_autoStopRequested || !mounted) break;

          usedServer = servers[sharedServerCursor % servers.length];
          updateSlot('Mở link (${usedServer.displayName})');

          await _resetToPhonePageOn(slot.controller, baseUrl);

          final pageType = await _waitForPageTypeOn(
            slot.controller,
            ['PHONE_PAGE', 'FORM_PAGE'],
            timeoutMs: 15000,
          );
          if (_autoStopRequested || !mounted) break;
          if (pageType == 'FORM_PAGE') {
            otpVerified = true;
            break;
          }
          if (pageType != 'PHONE_PAGE') {
            failReason = 'Không tải được trang nhập SĐT';
            continue;
          }

          updateSlot('Thuê số (${usedServer.displayName})');
          OtpRentalResult rental;
          try {
            rental = await OtpService.rentPhone(
              provider: provider,
              token: token,
              serviceId: usedServer.id,
            );
          } catch (e) {
            final err = e.toString().replaceFirst('Exception: ', '');
            failReason = 'Lỗi thuê số: $err';
            if (config.autoSwitchServer && servers.length > 1) {
              sharedServerCursor = (sharedServerCursor + 1) % servers.length;
              await Future.delayed(const Duration(milliseconds: 700));
              continue;
            }
            break;
          }

          rentedPhone = rental.phone;
          final orderId = rental.orderId;
          final rentalPrice = (rental.price != null && rental.price! > 0)
              ? rental.price!
              : usedServer.price;

          updateSlot('Điền SĐT $rentedPhone');
          await _fillWebFieldsOn(slot.controller, {'phone': rentedPhone});
          await Future.delayed(const Duration(milliseconds: 600));
          final sent = await _autoClickSendCodeButtonOn(slot.controller);
          if (!sent) {
            await OtpService.cancelRental(
                provider: provider, token: token, orderId: orderId);
            failReason = 'Không thấy nút Gửi mã';
            continue;
          }

          final expireAt =
              DateTime.now().add(Duration(seconds: _otpTimeoutSeconds));
          String? gotOtp;
          while (DateTime.now().isBefore(expireAt) &&
              !_autoStopRequested &&
              mounted) {
            final rem = expireAt.difference(DateTime.now()).inSeconds;
            updateSlot('Chờ OTP ($rentedPhone) ${rem}s');
            try {
              final check = await OtpService.checkOtp(
                provider: provider,
                token: token,
                orderId: orderId,
              );
              if (check.status == OtpCheckStatus.success &&
                  check.otp != null &&
                  check.otp!.isNotEmpty) {
                gotOtp = check.otp!;
                break;
              } else if (check.status == OtpCheckStatus.expired ||
                  check.status == OtpCheckStatus.cancelled) {
                break;
              }
            } catch (_) {}
            await Future.delayed(const Duration(milliseconds: 2500));
          }

          if (_autoStopRequested || !mounted) {
            if (gotOtp == null) {
              await OtpService.cancelRental(
                  provider: provider, token: token, orderId: orderId);
            }
            break;
          }

          if (gotOtp == null || gotOtp.isEmpty) {
            await OtpService.cancelRental(
                provider: provider, token: token, orderId: orderId);
            failReason = 'Quá ${_otpTimeoutSeconds}s không có OTP';
            if (config.autoSwitchServer && servers.length > 1) {
              sharedServerCursor = (sharedServerCursor + 1) % servers.length;
              await Future.delayed(const Duration(milliseconds: 800));
            }
            continue;
          }

          receivedOtp = gotOtp;
          personCost = rentalPrice;
          if (mounted) {
            setState(() => _autoTotalSpent += personCost);
          }

          updateSlot('Xác thực OTP $receivedOtp');
          await _fillWebFieldsOn(slot.controller, {'otp': receivedOtp});
          await Future.delayed(const Duration(milliseconds: 600));
          await _autoClickVerifyButtonOn(slot.controller);

          final nextPage = await _waitForPageTypeOn(
              slot.controller, ['FORM_PAGE'],
              timeoutMs: 15000);
          if (nextPage == 'FORM_PAGE') {
            otpVerified = true;
            break;
          } else {
            failReason = 'Xác thực OTP ($receivedOtp) không vào được Form';
            break;
          }
        }

        if (_autoStopRequested || !mounted) break;

        if (!otpVerified) {
          logs.add(AutoRunPersonLog(
            index: i,
            name: personName,
            phone: rentedPhone,
            otp: receivedOtp,
            serverName: usedServer.displayName,
            serverId: usedServer.id,
            cost: personCost,
            status: AutoPersonStatus.failed,
            message: failReason.isEmpty ? 'Lỗi OTP' : failReason,
            timestamp: DateTime.now(),
          ));
          updateSlot('Thất bại');
          if (mounted) setState(() => _autoDoneCount++);
          continue;
        }

        updateSlot('Điền thông tin...');
        await Future.delayed(const Duration(milliseconds: 600));
        await _fillPersonOn(slot.controller, person);
        await _waitForFillCompletionOn(slot.controller, timeoutMs: 25000);
        await Future.delayed(const Duration(milliseconds: 800));

        updateSlot('Chụp ảnh...');
        final screenshotPath = await _captureBoundaryScreenshot(
          boundaryKey: slot.repaintKey,
          saveFolder: config.saveFolder,
          eventLabel: config.eventLabel,
          personIndex: i,
          personName: personName,
        );

        bool submitted = true;
        bool confirmed = false;
        if (config.autoSubmit) {
          updateSlot('Đang gửi form...');
          submitted = await _submitFormOn(slot.controller);
          if (submitted) {
            confirmed =
                await _waitForSubmitSuccessOn(slot.controller, timeoutMs: 12000);
          }
        }

        logs.add(AutoRunPersonLog(
          index: i,
          name: personName,
          phone: rentedPhone,
          otp: receivedOtp,
          serverName: usedServer.displayName,
          serverId: usedServer.id,
          cost: personCost,
          status:
              submitted ? AutoPersonStatus.success : AutoPersonStatus.failed,
          message: !submitted
              ? 'Không thấy nút Gửi'
              : (confirmed
                  ? 'Gửi thành công${screenshotPath != null ? " • Đã lưu ảnh" : ""}'
                  : 'Đã bấm Gửi${screenshotPath != null ? " • Đã lưu ảnh" : ""}'),
          screenshotPath: screenshotPath,
          timestamp: DateTime.now(),
        ));
        updateSlot('Hoàn tất');
        if (mounted) {
          setState(() {
            _autoDoneCount++;
            _autoStatusText =
                'Đang chạy $workerCount luồng song song ($_autoDoneCount/$_autoTotalCount)';
          });
        }
      }
    }

    _setAutoStatus('Đang chạy $workerCount luồng song song (0/$_autoTotalCount)');
    await Future.wait(workers.map(runWorker));
    logs.sort((a, b) => a.index.compareTo(b.index));
  }

  Future<void> _resetToPhonePageOn(
      win_web.WebviewController ctrl, String baseUrl) async {
    try {
      final clicked = await ctrl.executeScript('''
        (function() {
          const back = document.querySelector('.backIcon, .logo-item .backIcon, [class*="backIcon"]');
          if (back && back.offsetParent !== null) { back.click(); return true; }
          return false;
        })();
      ''');
      if (clicked == true || clicked == 'true' || clicked == 1) {
        await Future.delayed(const Duration(milliseconds: 800));
        if (await _detectWebPageTypeOn(ctrl) == 'PHONE_PAGE') return;
      }
      await ctrl.executeScript('''
        (function() {
          try { localStorage.clear(); } catch (_) {}
          try { sessionStorage.clear(); } catch (_) {}
        })();
      ''');
      await ctrl.clearCookies();
    } catch (_) {}
    Uri uri = Uri.parse(baseUrl);
    if (!uri.hasScheme) uri = Uri.parse('https://$baseUrl');
    await ctrl.loadUrl(uri.toString());
    await Future.delayed(const Duration(milliseconds: 1200));
    if (await _detectWebPageTypeOn(ctrl) != 'PHONE_PAGE') {
      try {
        await ctrl.executeScript('''
          (function() {
            const back = document.querySelector('.backIcon, .logo-item .backIcon, [class*="backIcon"]');
            if (back && back.offsetParent !== null) back.click();
          })();
        ''');
        await Future.delayed(const Duration(milliseconds: 800));
      } catch (_) {}
    }
  }

  Future<String> _detectWebPageTypeOn(win_web.WebviewController ctrl) async {
    try {
      final raw = await ctrl.executeScript('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const bodyTxt = norm(document.body ? document.body.innerText : '');
          const selects = document.querySelectorAll('.el-select input, input[role="combobox"]');
          const inputs = Array.from(document.querySelectorAll('input, textarea')).filter(i => i.offsetParent !== null);
          const hasFormKeywords = (bodyTxt.includes('vai tro') && bodyTxt.includes('benh vien')) ||
            (bodyTxt.includes('phong ban') && bodyTxt.includes('chuc danh')) ||
            selects.length >= 2;
          if (hasFormKeywords) return 'FORM_PAGE';
          const hasPhone = inputs.some(i => {
            const p = norm((i.placeholder || '') + ' ' + (i.name || '') + ' ' + (i.closest('.el-form-item')?.innerText || ''));
            return i.type === 'tel' || p.includes('sdt') || p.includes('dien thoai') || p.includes('phone');
          });
          const hasSendBtn = Array.from(document.querySelectorAll('button, a')).some(b => {
            if (b.offsetParent === null) return false;
            const t = norm(b.innerText || '');
            return t.includes('gui ma') || t.includes('xac thuc') || t.includes('nhan ma');
          });
          if (hasPhone || hasSendBtn) return 'PHONE_PAGE';
          if (bodyTxt.includes('chuc mung') || bodyTxt.includes('thanh cong') ||
              bodyTxt.includes('cam on') || bodyTxt.includes('hoan tat') ||
              bodyTxt.includes('da dang ky') || bodyTxt.includes('success')) return 'SUCCESS_PAGE';
          return 'UNKNOWN';
        })();
      ''');
      return (raw ?? 'UNKNOWN').toString().replaceAll('"', '').trim();
    } catch (_) {
      return 'UNKNOWN';
    }
  }

  Future<String> _waitForPageTypeOn(
      win_web.WebviewController ctrl, List<String> expected,
      {int timeoutMs = 15000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline) && !_autoStopRequested && mounted) {
      final type = await _detectWebPageTypeOn(ctrl);
      if (expected.contains(type)) return type;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return 'TIMEOUT';
  }

  Future<void> _fillWebFieldsOn(
      win_web.WebviewController ctrl, Map<String, String> data) async {
    final payload = jsonEncode(data);
    await ctrl.executeScript('''
      (function() {
        const data = $payload;
        const norm = (s) => (s || '').toString().toLowerCase()
          .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
          .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
        const inputs = Array.from(document.querySelectorAll('input, textarea'));
        function exactLabelOf(el) {
          let txt = '';
          if (el.id) {
            const label = document.querySelector('label[for="' + el.id + '"]');
            if (label) txt += ' ' + (label.innerText || '');
          }
          const field = el.closest('.el-form-item, .form-group, [class*="form-item"]');
          if (field) {
            const label = field.querySelector('label, .el-form-item__label');
            if (label) txt += ' ' + (label.innerText || '');
          }
          return norm(txt);
        }
        function isOtpInput(el) {
          if (!el) return false;
          const lbl = exactLabelOf(el);
          const ac = (el.getAttribute('autocomplete') || '').toLowerCase();
          const maxLen = el.getAttribute('maxlength') || '';
          const im = (el.getAttribute('inputmode') || '').toLowerCase();
          if (ac === 'one-time-code') return true;
          if (el.closest('.el-input.code, .code')) return true;
          if (maxLen === '6' && (el.type === 'tel' || im === 'numeric')) return true;
          if (lbl === 'ma' || lbl.includes('ma otp') || lbl.includes('otp') || lbl.includes('ma xac thuc')) return true;
          return false;
        }
        function isPhoneInput(el) {
          if (!el || isOtpInput(el)) return false;
          const lbl = exactLabelOf(el);
          const minLen = el.getAttribute('minlength') || '';
          const maxLen = el.getAttribute('maxlength') || '';
          if (lbl === 'sdt' || lbl.includes('so dien thoai') || lbl.includes('dien thoai') || lbl.includes('phone')) return true;
          if (minLen === '9' && maxLen === '10') return true;
          if (el.closest('.el-input.inputCss, .inputCss') && maxLen === '10') return true;
          return false;
        }
        function setVal(el, val) {
          if (!el || val == null || val === '') return false;
          const proto = el instanceof HTMLTextAreaElement ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
          if (setter) setter.call(el, val); else el.value = val;
          el.focus();
          el.dispatchEvent(new Event('input', {bubbles: true}));
          el.dispatchEvent(new Event('change', {bubbles: true}));
          el.blur();
          return true;
        }
        if (data.phone) {
          const el = inputs.find(i => i.offsetParent !== null && isPhoneInput(i))
            || document.querySelector('input[minlength="9"][maxlength="10"], .inputCss input.el-input__inner, input[maxlength="10"]:not([autocomplete="one-time-code"])');
          setVal(el, data.phone);
        }
        if (data.otp) {
          const el = document.querySelector('input[autocomplete="one-time-code"], .el-input.code input.el-input__inner, input[maxlength="6"][inputmode="numeric"], input[maxlength="6"][type="tel"]')
            || inputs.find(i => i.offsetParent !== null && isOtpInput(i));
          setVal(el, data.otp);
        }
      })();
    ''');
  }

  Future<bool> _autoClickSendCodeButtonOn(win_web.WebviewController ctrl) async {
    try {
      final clicked = await ctrl.executeScript('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const btnCode = document.querySelector('button.btn-code');
          if (btnCode && !btnCode.disabled && btnCode.getAttribute('aria-disabled') !== 'true' && btnCode.offsetParent !== null) {
            btnCode.click();
            return true;
          }
          const btn = Array.from(document.querySelectorAll('button, a, div[role="button"], input[type="button"]'))
            .find(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true' && b.offsetParent !== null && ['gui ma','lay ma','nhan ma','nhan otp'].some(k => norm(b.innerText || b.value || '').includes(k)));
          if (!btn) return false;
          btn.click();
          return true;
        })();
      ''');
      return clicked == true || clicked == 'true' || clicked == 1;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _autoClickVerifyButtonOn(win_web.WebviewController ctrl) async {
    try {
      final clicked = await ctrl.executeScript('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const blueBtn = document.querySelector('button.blue-btn');
          if (blueBtn && !blueBtn.disabled && blueBtn.getAttribute('aria-disabled') !== 'true' && blueBtn.offsetParent !== null && norm(blueBtn.innerText || '').includes('xac thuc')) {
            blueBtn.click();
            return true;
          }
          const btn = Array.from(document.querySelectorAll('button, a, div[role="button"], input[type="button"], input[type="submit"]'))
            .find(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true' && b.offsetParent !== null && ['xac thuc','tiep tuc','dang nhap','xac nhan'].some(k => norm(b.innerText || b.value || '').includes(k)));
          if (!btn) return false;
          btn.click();
          return true;
        })();
      ''');
      return clicked == true || clicked == 'true' || clicked == 1;
    } catch (_) {
      return false;
    }
  }

  Future<void> _fillPersonOn(
      win_web.WebviewController ctrl, Map<String, String> p) async {
    final hospitalToFill =
        (p['hospital'] != null && p['hospital']!.trim().isNotEmpty)
            ? p['hospital']!.trim()
            : _selectedHospital;
    final payload = jsonEncode({
      'person': {
        'name': p['name'] ?? '',
        'department': p['department'] ?? '',
        'otherDepartment': p['otherDepartment'] ?? '',
        'role': p['role'] ?? '',
        'attendeeRole': 'Nguoi tham du',
        'hospital': hospitalToFill,
      },
      'enabled': _fillEnabled,
      'delays': _fillDelayMs,
    });
    await ctrl.executeScript('''
      window.__abbottFillState = { done: false, ok: false, error: '' };
      (async function() {
        try {
          const settings = $payload;
          const data = settings.person;
          const enabled = settings.enabled;
          const delays = settings.delays;
          const stepDelay = key => Math.max(0, Math.min(10000, Number(delays[key]) || 0));
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const delay = ms => new Promise(r => setTimeout(r, ms));
          function labelOf(el) {
            let txt = (el.placeholder || '') + ' ' + (el.name || '') + ' ' + (el.id || '');
            let pNode = el;
            for (let i = 0; i < 4 && pNode; i++, pNode = pNode.parentElement) txt += ' ' + (pNode.innerText || '');
            return norm(txt);
          }
          function setVal(el, val) {
            if (!el || !val) return false;
            const proto = el instanceof HTMLTextAreaElement ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
            Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, val);
            el.focus();
            el.dispatchEvent(new Event('input', {bubbles: true}));
            el.dispatchEvent(new Event('change', {bubbles: true}));
            return true;
          }
          if (enabled.name) {
            const inp = Array.from(document.querySelectorAll('input, textarea')).find(i => ['ho va ten','ho ten','name'].some(k => labelOf(i).includes(k)));
            if (inp) { setVal(inp, data.name); await delay(stepDelay('name')); }
          }
          async function fillDropdown(keywords, targetVal, fallbackIndex, waitMs, excluded = []) {
            if (!targetVal) return false;
            const selects = Array.from(document.querySelectorAll('.el-select input, input[role="combobox"]'));
            const input = selects.find(el => {
              const f = el.closest('.el-form-item, .form-group, [class*="form-item"]');
              const lbl = norm((f ? f.innerText : '') + ' ' + (el.placeholder || ''));
              return keywords.some(k => lbl.includes(k)) && !excluded.some(ex => lbl.includes(ex));
            }) || selects[fallbackIndex];
            if (!input) return false;
            input.click();
            await delay(waitMs);
            let opts = Array.from(document.querySelectorAll('.el-select-dropdown__item, [role="option"]')).filter(o => o.offsetParent !== null);
            const t = norm(targetVal);
            let best = opts.find(o => norm(o.innerText) === t) || opts.find(o => norm(o.innerText).includes(t) || t.includes(norm(o.innerText)));
            if (best) { best.click(); await delay(waitMs); return true; }
            return false;
          }
          if (enabled.attendeeRole) await fillDropdown(['vai tro','role'], data.attendeeRole, 0, stepDelay('attendeeRole'));
          if (enabled.hospital) await fillDropdown(['benh vien','hospital'], data.hospital, 1, stepDelay('hospital'));
          if (enabled.department) {
            await fillDropdown(['phong ban','khoa','department'], data.department, 2, stepDelay('department'), ['khac','other']);
            if (data.otherDepartment) {
              await delay(400);
              const otherInp = Array.from(document.querySelectorAll('input, textarea')).find(i => !i.closest('.el-select') && labelOf(i).includes('khac') && (labelOf(i).includes('phong ban') || labelOf(i).includes('khoa')));
              if (otherInp) { setVal(otherInp, data.otherDepartment); await delay(stepDelay('department')); }
            }
          }
          if (enabled.role) await fillDropdown(['chuc danh','title'], data.role, 3, stepDelay('role'));
          if (enabled.agreement) {
            const cb = Array.from(document.querySelectorAll('input[type="checkbox"]')).find(c => norm(c.closest('.el-checkbox, label')?.innerText || '').includes('dong y'));
            if (cb && !cb.checked) { cb.click(); await delay(stepDelay('agreement')); }
          }
          window.__abbottFillState = { done: true, ok: true, error: '' };
        } catch (e) {
          window.__abbottFillState = { done: true, ok: false, error: String(e) };
        }
      })();
    ''');
  }

  Future<bool> _waitForFillCompletionOn(win_web.WebviewController ctrl,
      {int timeoutMs = 25000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline) && !_autoStopRequested && mounted) {
      try {
        final raw = await ctrl.executeScript(
            'JSON.stringify(window.__abbottFillState || {done: false})');
        if (raw != null) {
          var s = raw.toString().trim();
          if (s.startsWith('"') && s.endsWith('"')) s = jsonDecode(s).toString();
          final map = jsonDecode(s);
          if (map is Map && map['done'] == true) return map['ok'] == true;
        }
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<bool> _submitFormOn(win_web.WebviewController ctrl) async {
    try {
      final res = await ctrl.executeScript('''
        (function() {
          const norm = (s) => (s || '').toString().toLowerCase()
            .normalize('NFD').replace(/[\\u0300-\\u036f]/g, '')
            .replace(/đ/g, 'd').replace(/\\s+/g, ' ').trim();
          const btn = Array.from(document.querySelectorAll('button, input[type="submit"], input[type="button"], a'))
            .find(b => !b.disabled && b.offsetParent !== null && !norm(b.innerText || b.value || '').includes('gui ma') &&
              ['gui','xac nhan','submit','dang ky','hoan tat'].some(k => norm(b.innerText || b.value || '').includes(k)));
          if (!btn) return false;
          btn.click();
          return true;
        })();
      ''');
      return res == true || res == 'true' || res == 1;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _waitForSubmitSuccessOn(win_web.WebviewController ctrl,
      {int timeoutMs = 12000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline) && !_autoStopRequested && mounted) {
      final t = await _detectWebPageTypeOn(ctrl);
      if (t == 'SUCCESS_PAGE' || t == 'PHONE_PAGE') return true;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  Future<String?> _captureBoundaryScreenshot({
    required GlobalKey boundaryKey,
    required String saveFolder,
    required String eventLabel,
    required int personIndex,
    required String personName,
  }) async {
    try {
      final dir = Directory(saveFolder);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final idxStr = (personIndex + 1).toString().padLeft(2, '0');
      final safeEvent = AutoPilotUtils.sanitizeFileName(eventLabel);
      final safeName = AutoPilotUtils.sanitizeFileName(personName);
      final fullPath =
          '${dir.path}${Platform.pathSeparator}${safeEvent}_${idxStr}_$safeName.png';
      final boundary =
          boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      await WidgetsBinding.instance.endOfFrame;
      await Future.delayed(const Duration(milliseconds: 200));
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) return null;
      await File(fullPath)
          .writeAsBytes(byteData.buffer.asUint8List(), flush: true);
      return fullPath;
    } catch (_) {
      return null;
    }
  }

  Widget _buildAutoPilotCard({required bool isDesktop}) {
    if (_isAutoRunning) {
      final progress =
          _autoTotalCount > 0 ? (_autoDoneCount / _autoTotalCount) : 0.0;
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              const Color(0xFF0EA5E9).withValues(alpha: 0.22),
              const Color(0xFF5EEAD4).withValues(alpha: 0.14),
            ],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: const Color(0xFF5EEAD4).withValues(alpha: 0.55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Color(0xFF5EEAD4)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isAutoPaused
                        ? 'AUTO-PILOT ĐANG TẠM DỪNG ($_autoDoneCount/$_autoTotalCount)'
                        : 'ĐANG CHẠY TỰ ĐỘNG ($_autoDoneCount/$_autoTotalCount)',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF5EEAD4),
                    ),
                  ),
                ),
                Text(
                  'Đã chi: ${AutoPilotUtils.formatCurrency(_autoTotalSpent)}đ',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFFDE047),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                color: const Color(0xFF5EEAD4),
                backgroundColor: Colors.white12,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _autoStatusText,
              style: const TextStyle(fontSize: 11, color: Colors.white),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (_autoActiveServerLabel.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Server: $_autoActiveServerLabel',
                style: const TextStyle(fontSize: 10, color: Colors.white60),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _isAutoPaused = !_isAutoPaused);
                      },
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: Icon(
                        _isAutoPaused
                            ? Icons.play_arrow_rounded
                            : Icons.pause_rounded,
                        size: 15,
                      ),
                      label: Text(
                        _isAutoPaused ? 'Tiếp tục' : 'Tạm dừng',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: FilledButton.icon(
                      onPressed: () {
                        setState(() {
                          _autoStopRequested = true;
                          _isAutoPaused = false;
                          _autoStatusText = 'Đang dừng và lập báo cáo...';
                        });
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.redAccent.shade700,
                        foregroundColor: Colors.white,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: const Icon(Icons.stop_rounded, size: 15),
                      label: const Text(
                        'Dừng & Báo cáo',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: isDesktop ? 38 : 34,
      child: FilledButton.icon(
        onPressed: _people.isEmpty ? null : _openAutoRunDialog,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF0EA5E9),
          foregroundColor: Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: const Icon(Icons.smart_toy_rounded, size: 17),
        label: const Text(
          'Chế Độ Tự Động (Chạy cả danh sách)',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.f5) {
            _reloadPage();
            return KeyEventResult.handled;
          }
          if (HardwareKeyboard.instance.isAltPressed) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _goBack();
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _goForward();
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.keyN) {
              if (_people.isNotEmpty) {
                setState(() {
                  _currentPersonIndex =
                      (_currentPersonIndex + 1) % _people.length;
                });
              }
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.keyP) {
              if (_people.isNotEmpty) {
                setState(() {
                  _currentPersonIndex = _currentPersonIndex > 0
                      ? _currentPersonIndex - 1
                      : _people.length - 1;
                });
              }
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.keyF) {
              _fillCurrentPersonInWeb();
              return KeyEventResult.handled;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 850;
          return Material(
            type: MaterialType.transparency,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF07111F), Color(0xFF102033), Color(0xFF08111E)],
                ),
              ),
              child: isDesktop
                  ? _buildDesktopLayout()
                  : SafeArea(child: _buildMobileLayout()),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDesktopLayout() {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Row(
        children: [
        // Sidebar (400px)
        Container(
          width: 400,
          decoration: BoxDecoration(
            color: const Color(0xFF0C1524),
            border: Border(
              right: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: Column(
            children: [
              _buildDesktopSidebarHeader(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildAttendeeCard(isDesktop: true),
                      const SizedBox(height: 10),
                      _buildAutoPilotCard(isDesktop: true),
                      const SizedBox(height: 10),
                      _buildPhoneAndOtpCard(isDesktop: true),
                      const SizedBox(height: 10),
                      _buildHospitalAndSubmitCard(isDesktop: true),
                      const SizedBox(height: 10),
                      _buildQuickCopySection(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        // Main Web Area
        Expanded(
          child: Column(
            children: [
              _buildDesktopBrowserBar(),
              if (_isPageLoading)
                const LinearProgressIndicator(
                  minHeight: 2.5,
                  color: Color(0xFF5EEAD4),
                  backgroundColor: Colors.transparent,
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: RepaintBoundary(
                      key: _webViewRepaintKey,
                      child: ColoredBox(
                        color: Colors.white,
                        child: _buildWebViewWidget(),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

  Widget _buildDesktopSidebarHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.2),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF5EEAD4), Color(0xFF38BDF8)],
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.flash_on_rounded,
                size: 16, color: Color(0xFF06211D)),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Abbott Helper',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    letterSpacing: .3,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Trợ lý đăng ký sự kiện',
                  style: TextStyle(fontSize: 10, color: Colors.white54),
                ),
              ],
            ),
          ),
          // ViOTP Balance badge
          InkWell(
            onTap: _isLoadingBalance
                ? null
                : () => _fetchBalance(showFeedback: true),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF5EEAD4).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: const Color(0xFF5EEAD4).withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_isLoadingBalance)
                    const SizedBox(
                      width: 10,
                      height: 10,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.5, color: Color(0xFF5EEAD4)),
                    )
                  else
                    const Icon(Icons.account_balance_wallet_rounded,
                        size: 12, color: Color(0xFF5EEAD4)),
                  const SizedBox(width: 4),
                  Text(
                    _activeBalance.isNotEmpty ? '$_activeProviderName: $_activeBalance' : 'Số dư $_activeProviderName',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF5EEAD4),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            tooltip: 'Cài đặt (Token, DS Người, Bệnh viện)',
            iconSize: 17,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => _showSettingsDialog(),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopBrowserBar() {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0C1524),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Quay lại (Alt+Left)',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white70),
            onPressed: _goBack,
          ),
          IconButton(
            tooltip: 'Tiến tới (Alt+Right)',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.arrow_forward_rounded, color: Colors.white70),
            onPressed: _goForward,
          ),
          IconButton(
            tooltip: 'Tải lại (F5)',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
            onPressed: _reloadPage,
          ),
          IconButton(
            tooltip: 'Mở lại link sự kiện ban đầu',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.home_rounded, color: Color(0xFF5EEAD4)),
            onPressed: () => _reloadOriginalEventUrl(showNotice: true),
          ),
          const SizedBox(width: 6),
          // Address Input Bar
          Expanded(
            child: Container(
              height: 36,
              padding: const EdgeInsets.fromLTRB(10, 0, 4, 0),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.link_rounded,
                      size: 16, color: Color(0xFF5EEAD4)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      focusNode: _urlFocusNode,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        fillColor: Colors.transparent,
                        filled: false,
                        hintText: 'Dán link trang đăng ký Abbott...',
                        hintStyle:
                            TextStyle(fontSize: 12, color: Colors.white38),
                        contentPadding: EdgeInsets.zero,
                      ),
                      onSubmitted: (_) => _loadUrl(),
                    ),
                  ),
                  if (_urlController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.clear_rounded,
                          size: 14, color: Colors.white38),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        setState(() => _urlController.clear());
                      },
                    ),
                  FilledButton(
                    onPressed: _loadUrl,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7)),
                    ),
                    child: const Text('Mở',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            tooltip: 'Mở bằng trình duyệt ngoài (Chrome/Edge)',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.open_in_browser_rounded),
            onPressed: _openInExternalBrowser,
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout() {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        toolbarHeight: 44,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text(
          'Abbott Helper',
          style: TextStyle(
              fontWeight: FontWeight.w800, letterSpacing: .2, fontSize: 16),
        ),
        actions: [
          if (_activeBalance.isNotEmpty)
            InkWell(
              onTap: () => _fetchBalance(showFeedback: true),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                margin: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF5EEAD4).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: const Color(0xFF5EEAD4).withValues(alpha: 0.3)),
                ),
                child: Text(
                  '$_activeProviderName: $_activeBalance',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF5EEAD4),
                  ),
                ),
              ),
            ),
          IconButton.filledTonal(
            tooltip: 'Mở lại link gốc',
            iconSize: 17,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.home_rounded, color: Color(0xFF5EEAD4)),
            onPressed: () => _reloadOriginalEventUrl(showNotice: true),
          ),
          const SizedBox(width: 4),
          IconButton.filledTonal(
            tooltip: 'Cài đặt',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => _showSettingsDialog(),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 4),
            child: Container(
              height: 38,
              padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
              decoration: _glassDecoration(radius: 14),
              child: Row(
                children: [
                  const Icon(Icons.link_rounded,
                      size: 16, color: Color(0xFF5EEAD4)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        fillColor: Colors.transparent,
                        filled: false,
                        hintText: 'Dán link Abbott...',
                        hintStyle:
                            TextStyle(fontSize: 12, color: Colors.white38),
                        contentPadding: EdgeInsets.zero,
                      ),
                      onSubmitted: (_) => _loadUrl(),
                    ),
                  ),
                  FilledButton(
                    onPressed: _loadUrl,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(46, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Mở',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ),
          if (_isPageLoading)
            const LinearProgressIndicator(
              minHeight: 2,
              color: Color(0xFF5EEAD4),
              backgroundColor: Colors.transparent,
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: RepaintBoundary(
                  key: _webViewRepaintKey,
                  child: ColoredBox(
                    color: Colors.white,
                    child: _buildWebViewWidget(),
                  ),
                ),
              ),
            ),
          ),
          _buildControlPanel(),
        ],
      ),
    );
  }

  Widget _buildWebViewWidget() {
    if (_isAutoRunning && _parallelWorkers.isNotEmpty && Platform.isWindows) {
      final cols = _parallelWorkers.length <= 2
          ? 2
          : (_parallelWorkers.length <= 4 ? 2 : 3);
      return Container(
        color: const Color(0xFF0B1322),
        padding: const EdgeInsets.all(6),
        child: GridView.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 6,
            mainAxisSpacing: 6,
            childAspectRatio: 0.72,
          ),
          itemCount: _parallelWorkers.length,
          itemBuilder: (context, idx) {
            final slot = _parallelWorkers[idx];
            return Container(
              decoration: BoxDecoration(
                color: const Color(0xFF101827),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFF5EEAD4).withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(9)),
                    ),
                    child: Text(
                      'Luồng #${slot.id + 1}: ${slot.personName} • ${slot.status}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF5EEAD4),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                          bottom: Radius.circular(9)),
                      child: RepaintBoundary(
                        key: slot.repaintKey,
                        child: ColoredBox(
                          color: Colors.white,
                          child: slot.initialized
                              ? win_web.Webview(slot.controller)
                              : const Center(
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                ),
                        ),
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
    if (Platform.isWindows) {
      if (_isWindowsWebviewInitialized && _windowsWebviewController != null) {
        return win_web.Webview(_windowsWebviewController!);
      } else {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Color(0xFF5EEAD4),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Đang khởi tạo WebView Windows...',
                style: TextStyle(
                  color: Colors.grey.shade700,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        );
      }
    } else if (_webViewController != null) {
      return WebViewWidget(controller: _webViewController!);
    } else {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.devices, size: 48, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            const Text(
              'WebView nhúng chỉ hoạt động trên Android & Windows.',
              style: TextStyle(
                color: Colors.black87,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Bạn có thể copy số, OTP và dùng trình duyệt bên ngoài.',
              style: TextStyle(
                color: Colors.grey.shade600,
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }
  }

  BoxDecoration _glassDecoration({double radius = 24}) {
    return BoxDecoration(
      color: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.28),
          blurRadius: 24,
          offset: const Offset(0, 12),
        ),
      ],
    );
  }

  Widget _valuePill(
      String value, String hint, IconData icon, VoidCallback? onCopy) {
    return InkWell(
      onTap: onCopy,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 29,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Row(
          children: [
            Icon(icon, color: Colors.white70, size: 14),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                value.isEmpty ? hint : value,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: value.isEmpty ? Colors.white38 : Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                  letterSpacing: .3,
                ),
              ),
            ),
            if (value.isNotEmpty)
              const Icon(Icons.copy_rounded, size: 12, color: Colors.white38),
          ],
        ),
      ),
    );
  }

  Widget _infoTag(IconData icon, String text, Color color) {
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickCopyChip(
      String label, String value, IconData icon, Color color) {
    final hasVal = value.trim().isNotEmpty;
    return InkWell(
      onTap: hasVal ? () => _copy(value, label) : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: hasVal
              ? color.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: hasVal
                ? color.withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: hasVal ? color : Colors.white38),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: hasVal ? color : Colors.white38,
              ),
            ),
            if (hasVal) ...[
              const SizedBox(width: 4),
              Icon(Icons.copy_rounded,
                  size: 10, color: color.withValues(alpha: 0.7)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildQuickCopySection() {
    final hasPerson = _people.isNotEmpty;
    final current = hasPerson ? _people[_currentPersonIndex] : null;
    final dept = current?['department'] == 'Khac'
        ? (current?['otherDepartment'] ?? '')
        : (current?['department'] ?? '');

    return Container(
      padding: const EdgeInsets.all(9),
      decoration: _glassDecoration(radius: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.content_copy_rounded,
                  size: 13, color: Color(0xFF5EEAD4)),
              SizedBox(width: 6),
              Text(
                'Sao chép nhanh 1-chạm',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _quickCopyChip('Họ tên', current?['name'] ?? '',
                  Icons.person_outline, const Color(0xFF5EEAD4)),
              _quickCopyChip('SĐT', _currentPhoneNumber, Icons.phone_rounded,
                  const Color(0xFF93C5FD)),
              _quickCopyChip('OTP', _currentOtp, Icons.password_rounded,
                  const Color(0xFFFDE047)),
              _quickCopyChip(
                  'BV',
                  (current?['hospital'] ?? '').isNotEmpty
                      ? current!['hospital']!
                      : _selectedHospital,
                  Icons.local_hospital_outlined,
                  const Color(0xFF67E8F9)),
              _quickCopyChip('Khoa', dept, Icons.domain_rounded,
                  const Color(0xFFA7F3D0)),
              _quickCopyChip('Chức danh', current?['role'] ?? '',
                  Icons.badge_outlined, const Color(0xFFF0ABFC)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAttendeeCard({required bool isDesktop}) {
    if (_people.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: _glassDecoration(radius: 14),
        child: Column(
          children: [
            const Icon(Icons.people_outline_rounded,
                size: 32, color: Colors.white38),
            const SizedBox(height: 6),
            const Text(
              'Chưa có dữ liệu người tham dự',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.white70),
            ),
            const SizedBox(height: 3),
            const Text(
              'Bấm nút bên dưới để dán danh sách',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: () => _showSettingsDialog(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Nhập danh sách ngay',
                  style: TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
    }

    final current = _people[_currentPersonIndex];
    final hosp = (current['hospital'] ?? '').trim().isNotEmpty
        ? current['hospital']!.trim()
        : _selectedHospital;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF5EEAD4).withValues(alpha: 0.14),
            const Color(0xFFF0ABFC).withValues(alpha: 0.08),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                onTap: _showPersonSelectionSheet,
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF5EEAD4),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '#${_currentPersonIndex + 1}/${_people.length}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 10,
                          color: Color(0xFF06211D),
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.arrow_drop_down,
                          size: 13, color: Color(0xFF06211D)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  current['name'] ?? '',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 13.5,
                    color: Colors.white,
                    height: 1.15,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              IconButton.filledTonal(
                tooltip: 'Điền người này vào Web (Alt+F)',
                visualDensity: VisualDensity.compact,
                iconSize: 15,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 28, minHeight: 28),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7)),
                ),
                icon: const Icon(Icons.auto_fix_high_rounded),
                onPressed: _fillCurrentPersonInWeb,
              ),
              const SizedBox(width: 4),
              IconButton.filledTonal(
                tooltip: 'Người trước (Alt+P)',
                visualDensity: VisualDensity.compact,
                iconSize: 15,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 28, minHeight: 28),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7)),
                ),
                icon: const Icon(Icons.navigate_before_rounded),
                onPressed: () {
                  setState(() {
                    _currentPersonIndex = _currentPersonIndex > 0
                        ? _currentPersonIndex - 1
                        : _people.length - 1;
                  });
                },
              ),
              const SizedBox(width: 4),
              IconButton.filled(
                tooltip: 'Người tiếp theo (Alt+N)',
                visualDensity: VisualDensity.compact,
                iconSize: 15,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 28, minHeight: 28),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7)),
                ),
                icon: const Icon(Icons.navigate_next_rounded),
                onPressed: () {
                  setState(() {
                    _currentPersonIndex =
                        _currentPersonIndex < _people.length - 1
                            ? _currentPersonIndex + 1
                            : 0;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              _infoTag(
                Icons.badge_outlined,
                current['role'] ?? 'Chức vụ',
                const Color(0xFFF0ABFC),
              ),
              _infoTag(
                Icons.domain_rounded,
                current['department'] == 'Khac' &&
                        (current['otherDepartment'] ?? '').trim().isNotEmpty
                    ? 'Khác: ${current['otherDepartment']!.trim()}'
                    : (current['department'] ?? 'Khoa'),
                const Color(0xFF5EEAD4),
              ),
              _infoTag(
                Icons.local_hospital_rounded,
                hosp,
                const Color(0xFF93C5FD),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneAndOtpCard({required bool isDesktop}) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: _glassDecoration(radius: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 0. Provider switcher header
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              children: [
                const Text(
                  'Nguồn OTP:',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.white70,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => _switchOtpProvider(OtpProviderType.viotp),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: _otpProvider == OtpProviderType.viotp
                          ? const Color(0xFF5EEAD4).withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _otpProvider == OtpProviderType.viotp
                            ? const Color(0xFF5EEAD4)
                            : Colors.white.withValues(alpha: 0.1),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      'ViOTP',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: _otpProvider == OtpProviderType.viotp ? FontWeight.bold : FontWeight.normal,
                        color: _otpProvider == OtpProviderType.viotp ? const Color(0xFF5EEAD4) : Colors.white60,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => _switchOtpProvider(OtpProviderType.hupsms),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: _otpProvider == OtpProviderType.hupsms
                          ? const Color(0xFF5EEAD4).withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _otpProvider == OtpProviderType.hupsms
                            ? const Color(0xFF5EEAD4)
                            : Colors.white.withValues(alpha: 0.1),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      'HupSMS',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: _otpProvider == OtpProviderType.hupsms ? FontWeight.bold : FontWeight.normal,
                        color: _otpProvider == OtpProviderType.hupsms ? const Color(0xFF5EEAD4) : Colors.white60,
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _fetchServiceId(showMessage: true, forcePicker: true),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _activeServiceId != null
                          ? const Color(0xFF5EEAD4).withValues(alpha: 0.12)
                          : Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _activeServiceId != null
                            ? const Color(0xFF5EEAD4).withValues(alpha: 0.35)
                            : Colors.white.withValues(alpha: 0.1),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.dns_rounded,
                          size: 11,
                          color: _activeServiceId != null
                              ? const Color(0xFF5EEAD4)
                              : Colors.white60,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _activeServiceId != null
                              ? 'Server ID: $_activeServiceId'
                              : 'Chọn Server',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _activeServiceId != null
                                ? const Color(0xFF5EEAD4)
                                : Colors.white70,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(Icons.arrow_drop_down,
                            size: 13, color: Colors.white54),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 1. Phone row
          Row(
            children: [
              FilledButton(
                onPressed: (_isGettingPhone || _isLoadingService)
                    ? null
                    : _getPhoneNumber,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _loadingIcon(_isGettingPhone || _isLoadingService,
                        Icons.phone_android_rounded),
                    const SizedBox(width: 4),
                    const Text('Lấy Số',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _valuePill(
                  _currentPhoneNumber,
                  'Số điện thoại...',
                  Icons.call_rounded,
                  _currentPhoneNumber.isEmpty
                      ? null
                      : () => _copy(_currentPhoneNumber, 'Số điện thoại'),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Điền SĐT vào Web',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 34, minHeight: 32),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.content_paste_go_rounded),
                onPressed:
                    _currentPhoneNumber.isEmpty ? null : _fillPhoneInWeb,
              ),
            ],
          ),
          const SizedBox(height: 7),
          // 2. OTP row
          Row(
            children: [
              FilledButton(
                onPressed: _isGettingOtp ? _cancelOtpWaiting : _getOtp,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  backgroundColor:
                      _isGettingOtp ? Colors.orange.shade800 : null,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _loadingIcon(_isGettingOtp, Icons.mark_email_read_rounded),
                    const SizedBox(width: 4),
                    Text(_isGettingOtp ? 'Dừng' : 'Lấy OTP',
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _valuePill(
                  _currentOtp,
                  _otpStatusText.isNotEmpty ? _otpStatusText : 'Mã OTP...',
                  Icons.password_rounded,
                  _currentOtp.isEmpty ? null : () => _copy(_currentOtp, 'OTP'),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Điền OTP vào Web',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 34, minHeight: 32),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.content_paste_go_rounded),
                onPressed: _currentOtp.isEmpty ? null : _fillOtpInWeb,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHospitalAndSubmitCard({required bool isDesktop}) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: _glassDecoration(radius: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Hospital selector row
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _hospitals.contains(_selectedHospital)
                          ? _selectedHospital
                          : (_hospitals.isNotEmpty ? _hospitals.first : null),
                      isExpanded: true,
                      icon: const Icon(Icons.arrow_drop_down,
                          size: 18, color: Color(0xFF5EEAD4)),
                      dropdownColor: const Color(0xFF101827),
                      style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white,
                          fontWeight: FontWeight.w600),
                      items: _hospitals
                          .map((h) => DropdownMenuItem(
                                value: h,
                                child: Text(h, overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedHospital = val);
                          _savePreferences();
                        }
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Gán BV này cho TẤT CẢ người trong danh sách',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 34, minHeight: 32),
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.done_all_rounded,
                    color: Color(0xFF5EEAD4)),
                onPressed:
                    _people.isEmpty ? null : () => _applyHospitalToAll(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Action buttons
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: FilledButton.icon(
                    onPressed: _people.isEmpty ? null : _fillCurrentPersonInWeb,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF5EEAD4),
                      foregroundColor: const Color(0xFF06211D),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      padding: EdgeInsets.zero,
                    ),
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 14),
                    label: const Text(
                      'Điền Thông Tin',
                      style:
                          TextStyle(fontWeight: FontWeight.w900, fontSize: 11.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: FilledButton.icon(
                    onPressed: _submitFormInWeb,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFF0ABFC),
                      foregroundColor: const Color(0xFF1E0824),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      padding: EdgeInsets.zero,
                    ),
                    icon: const Icon(Icons.send_rounded, size: 13),
                    label: const Text(
                      'Gửi Form',
                      style:
                          TextStyle(fontWeight: FontWeight.w900, fontSize: 11.5),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPersonSelectionContent(BuildContext ctx) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 8, bottom: 4),
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Danh sách người tham gia (${_people.length})',
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.bold),
              ),
              Text(
                'Đang chọn: #${_currentPersonIndex + 1}',
                style: const TextStyle(
                    fontSize: 12, color: Color(0xFF5EEAD4)),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Colors.white12),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: _people.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 1, color: Colors.white10),
            itemBuilder: (context, index) {
              final p = _people[index];
              final isSelected = index == _currentPersonIndex;
              final hosp = (p['hospital'] ?? '').trim().isNotEmpty
                  ? p['hospital']!.trim()
                  : _selectedHospital;

              return ListTile(
                dense: true,
                selected: isSelected,
                selectedTileColor:
                    const Color(0xFF5EEAD4).withValues(alpha: 0.12),
                leading: CircleAvatar(
                  radius: 12,
                  backgroundColor: isSelected
                      ? const Color(0xFF5EEAD4)
                      : Colors.white.withValues(alpha: 0.1),
                  foregroundColor:
                      isSelected ? const Color(0xFF06211D) : Colors.white70,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(
                        fontSize: 10, fontWeight: FontWeight.bold),
                  ),
                ),
                title: Text(
                  p['name'] ?? '',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        isSelected ? FontWeight.bold : FontWeight.w600,
                    color:
                        isSelected ? const Color(0xFF5EEAD4) : Colors.white,
                  ),
                ),
                subtitle: Text(
                  '${p['role'] ?? 'Chức danh'} • ${p['department'] == 'Khac' && (p['otherDepartment'] ?? '').trim().isNotEmpty ? 'Khác: ${p['otherDepartment']!.trim()}' : (p['department'] ?? 'Khoa')}\n$hosp',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.65),
                  ),
                ),
                trailing: isSelected
                    ? const Icon(Icons.check_circle_rounded,
                        color: Color(0xFF5EEAD4), size: 18)
                    : null,
                onTap: () {
                  setState(() => _currentPersonIndex = index);
                  Navigator.pop(ctx);
                },
              );
            },
          ),
        ),
      ],
    );
  }

  void _showPersonSelectionSheet() {
    if (_people.isEmpty) return;
    final isDesktop = MediaQuery.of(context).size.width >= 850;
    if (isDesktop) {
      showDialog(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: const Color(0xFF101827),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 580),
            child: _buildPersonSelectionContent(ctx),
          ),
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        backgroundColor: const Color(0xFF101827),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (ctx) => SafeArea(
          child: _buildPersonSelectionContent(ctx),
        ),
      );
    }
  }

  Widget _loadingIcon(bool loading, IconData icon) {
    if (!loading) return Icon(icon, size: 15);
    return const SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }

  Widget _buildControlPanel() {
    final screenH = MediaQuery.of(context).size.height;
    final hasPerson = _people.isNotEmpty;
    final currentName = hasPerson
        ? (_people[_currentPersonIndex]['name'] ?? 'Người #${_currentPersonIndex + 1}')
        : 'Chưa có danh sách';

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: _glassDecoration(radius: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Thanh tiêu đề gọn: Người hiện tại + Auto + Nút Mở rộng / Thu gọn
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: hasPerson ? _showPersonSelectionSheet : _showSettingsDialog,
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF5EEAD4),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          hasPerson
                              ? '#${_currentPersonIndex + 1}/${_people.length}'
                              : '0/0',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF06211D),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _isAutoRunning && _autoStatusText.isNotEmpty
                              ? _autoStatusText
                              : currentName,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (_isAutoRunning)
                SizedBox(
                  height: 26,
                  child: FilledButton(
                    onPressed: () {
                      setState(() {
                        _autoStopRequested = true;
                        _isAutoPaused = false;
                      });
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.redAccent.shade700,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7)),
                    ),
                    child: const Text('Dừng',
                        style: TextStyle(
                            fontSize: 10.5, fontWeight: FontWeight.bold)),
                  ),
                )
              else
                SizedBox(
                  height: 26,
                  child: FilledButton.icon(
                    onPressed: hasPerson ? _openAutoRunDialog : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0EA5E9),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7)),
                    ),
                    icon: const Icon(Icons.smart_toy_rounded, size: 13),
                    label: const Text('Auto',
                        style: TextStyle(
                            fontSize: 10.5, fontWeight: FontWeight.bold)),
                  ),
                ),
              const SizedBox(width: 6),
              InkWell(
                onTap: () => setState(
                    () => _isMobilePanelExpanded = !_isMobilePanelExpanded),
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _isMobilePanelExpanded ? 'Thu gọn' : 'Mở rộng',
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF5EEAD4)),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _isMobilePanelExpanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_up_rounded,
                        size: 16,
                        color: const Color(0xFF5EEAD4),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Dải nút thao tác nhanh 1-chạm (luôn hiển thị gọn, không che WebView)
          if (!_isMobilePanelExpanded)
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: FilledButton(
                      onPressed: (_isGettingPhone || _isLoadingService)
                          ? null
                          : _getPhoneNumber,
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text(
                        _isGettingPhone ? '...' : 'Lấy Số',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: FilledButton(
                      onPressed: _isGettingOtp ? _cancelOtpWaiting : _getOtp,
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            _isGettingOtp ? Colors.orange.shade800 : null,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text(
                        _isGettingOtp
                            ? 'Dừng'
                            : (_currentOtp.isNotEmpty ? _currentOtp : 'OTP'),
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: FilledButton(
                      onPressed: hasPerson ? _fillCurrentPersonInWeb : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF5EEAD4),
                        foregroundColor: const Color(0xFF06211D),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Điền',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w900)),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: FilledButton(
                      onPressed: _submitFormInWeb,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF0ABFC),
                        foregroundColor: const Color(0xFF1E0824),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Gửi',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w900)),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                SizedBox(
                  width: 34,
                  height: 32,
                  child: IconButton.filledTonal(
                    tooltip: 'Người tiếp theo',
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.navigate_next_rounded),
                    onPressed: hasPerson
                        ? () {
                            setState(() {
                              _currentPersonIndex =
                                  (_currentPersonIndex + 1) % _people.length;
                            });
                          }
                        : null,
                  ),
                ),
              ],
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (screenH * 0.45).clamp(220.0, 420.0),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildAutoPilotCard(isDesktop: false),
                    const SizedBox(height: 6),
                    _buildPhoneAndOtpCard(isDesktop: false),
                    const SizedBox(height: 6),
                    _buildHospitalAndSubmitCard(isDesktop: false),
                    const SizedBox(height: 6),
                    _buildAttendeeCard(isDesktop: false),
                    const SizedBox(height: 6),
                    _buildQuickCopySection(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showSettingsDialog() async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PeopleEditorDialog(
        initialPeople: _people,
        viotpTokenController: _viotpTokenController,
        hupsmsTokenController: _hupsmsTokenController,
        initialOtpProvider: _otpProvider,
        initialEnabled: _fillEnabled,
        initialDelays: _fillDelayMs,
        initialHospitals: _hospitals,
        initialSelectedHospital: _selectedHospital,
        initialOtpTimeout: _otpTimeoutSeconds,
        initialViotpServiceId: _viotpServiceId,
        initialHupsmsServiceId: _hupsmsServiceId,
        initialEventUrl: _originalEventUrl.trim().isNotEmpty
            ? _originalEventUrl.trim()
            : _urlController.text.trim(),
        initialScreenshotFolder: _screenshotSaveFolder,
      ),
    );

    if (result != null) {
      setState(() {
        _people = List<Map<String, String>>.from(result['people']);
        _fillEnabled = Map<String, bool>.from(result['enabled']);
        _fillDelayMs = Map<String, int>.from(result['delays']);
        if (result['hospitals'] != null) {
          _hospitals = List<String>.from(result['hospitals']);
        }
        if (result['selectedHospital'] != null) {
          _selectedHospital = result['selectedHospital'];
        }
        if (result['otpTimeout'] != null) {
          _otpTimeoutSeconds = result['otpTimeout'];
        }
        if (result['otpProvider'] != null && result['otpProvider'] is OtpProviderType) {
          _otpProvider = result['otpProvider'];
        }
        if (result.containsKey('viotpServiceId')) {
          _viotpServiceId = result['viotpServiceId'];
        }
        if (result.containsKey('hupsmsServiceId')) {
          _hupsmsServiceId = result['hupsmsServiceId'];
        }
        if (result['eventUrl'] != null &&
            result['eventUrl'].toString().trim().isNotEmpty) {
          final importedUrl = result['eventUrl'].toString().trim();
          _originalEventUrl = importedUrl;
          _urlController.text = importedUrl;
        }
        if (result['screenshotFolder'] != null &&
            result['screenshotFolder'].toString().trim().isNotEmpty) {
          _screenshotSaveFolder = result['screenshotFolder'].toString().trim();
        }
        if (_currentPersonIndex >= _people.length) {
          _currentPersonIndex = 0;
        }
      });
      _savePreferences();
      _fetchBalance();
    }
  }
}

const List<String> kDepartments = [
  'Khoa Noi Tim Mach',
  'Khoa Phau Thuat Gay Me - Hoi Suc',
  'Khoa Kham Benh & Cap Cuu',
  'Khoa Noi Tong Hop',
  'Khoa Duoc',
  'Khoa Hoi Suc Tich Cuc - Chong Doc',
  'Khoa Chan Thuong Chinh Hinh - Bong',
  'Khoa Chan Doan Hinh Anh',
  'Khoa Ngoai Tong Hop',
  'Khoa Than Nhan Tao',
  'Khoa Noi Tieu Hoa',
  'Khoa Kiem Soat Nhiem Khuan',
  'Khoa Huyet Hoc',
  'Khoa Noi Than Kinh',
  'Khoa Dieu Tri Yeu Cau',
  'Khoa Ngoai Tieu Hoa',
  'Khoa Benh Nhiet Doi',
  'Khoa Ngoai Than Kinh',
  'Khoa Hoa Sinh',
  'Khoa Phuc Hoi Chuc Nang',
  'Khoa Rang Ham Mat',
  'Khoa Ung Buou',
  'Khoa Tai Mui Hong',
  'Khoa Mat',
  'Khoa Vi Sinh',
  'Khoa Giai Phau Benh',
  'Khoa Da Lieu',
  'Phong Dieu Duong',
  'Ban Giam Doc',
  'Khoa Dinh Duong',
  'Khac'
];

const List<String> kTitles = [
  'Y Ta Truong/ Dieu Duong Truong',
  'Giam Doc',
  'Duoc sy',
  'Pho Giam Doc',
  'Truong Khoa',
  'Pho Khoa',
  'Bac Sy Dieu Tri',
  'Y ta/ Dieu duong'
];

class PeopleEditorDialog extends StatefulWidget {
  final List<Map<String, String>> initialPeople;
  final TextEditingController viotpTokenController;
  final TextEditingController hupsmsTokenController;
  final OtpProviderType initialOtpProvider;
  final Map<String, bool> initialEnabled;
  final Map<String, int> initialDelays;
  final List<String> initialHospitals;
  final String initialSelectedHospital;
  final int initialOtpTimeout;
  final int? initialViotpServiceId;
  final int? initialHupsmsServiceId;
  final String initialEventUrl;
  final String initialScreenshotFolder;

  const PeopleEditorDialog({
    super.key,
    required this.initialPeople,
    required this.viotpTokenController,
    required this.hupsmsTokenController,
    required this.initialOtpProvider,
    required this.initialEnabled,
    required this.initialDelays,
    required this.initialHospitals,
    required this.initialSelectedHospital,
    required this.initialOtpTimeout,
    this.initialViotpServiceId,
    this.initialHupsmsServiceId,
    this.initialEventUrl = '',
    this.initialScreenshotFolder = '',
  });

  @override
  State<PeopleEditorDialog> createState() => _PeopleEditorDialogState();
}

class _PeopleEditorDialogState extends State<PeopleEditorDialog> {
  late List<Map<String, String>> _people;
  late Map<String, bool> _enabled;
  late Map<String, int> _delays;
  late List<String> _hospitals;
  late String _selectedHospital;
  late int _otpTimeout;
  late OtpProviderType _selectedProvider;
  late TextEditingController _viotpServiceIdController;
  late TextEditingController _hupsmsServiceIdController;
  late String _eventUrl;
  late String _screenshotFolder;
  int _configReloadVersion = 0;
  bool _isFetchingServices = false;
  String _viotpServiceStatus = '';
  String _hupsmsServiceStatus = '';
  final TextEditingController _pasteController = TextEditingController();
  final TextEditingController _newHospitalController = TextEditingController();

  static const _fieldLabels = {
    'name': 'Họ và tên',
    'attendeeRole': 'Vai trò người tham dự',
    'hospital': 'Bệnh viện / Tỉnh',
    'department': 'Phòng ban / Khoa',
    'role': 'Chức danh',
    'agreement': 'Checkbox Đồng ý',
  };

  @override
  void initState() {
    super.initState();
    _people =
        List.from(widget.initialPeople.map((e) => Map<String, String>.from(e)));
    _enabled = Map<String, bool>.from(widget.initialEnabled);
    _delays = Map<String, int>.from(widget.initialDelays);
    _hospitals = List.from(widget.initialHospitals);
    _otpTimeout = widget.initialOtpTimeout;
    _selectedProvider = widget.initialOtpProvider;
    _viotpServiceIdController = TextEditingController(
        text: widget.initialViotpServiceId != null
            ? widget.initialViotpServiceId.toString()
            : '');
    _hupsmsServiceIdController = TextEditingController(
        text: widget.initialHupsmsServiceId != null
            ? widget.initialHupsmsServiceId.toString()
            : '');
    _eventUrl = widget.initialEventUrl;
    _screenshotFolder = widget.initialScreenshotFolder;
    if (_hospitals.isEmpty) {
      _hospitals = List.from(kDefaultHospitals);
    }
    _selectedHospital = widget.initialSelectedHospital;
    if (!_hospitals.contains(_selectedHospital)) {
      _selectedHospital = _hospitals.first;
    }

    for (var p in _people) {
      final h = p['hospital']?.trim();
      if (h == null || h.isEmpty) {
        p['hospital'] = _selectedHospital;
      } else if (!_hospitals.contains(h)) {
        _hospitals.add(h);
      }
    }
  }

  @override
  void dispose() {
    _pasteController.dispose();
    _newHospitalController.dispose();
    _viotpServiceIdController.dispose();
    _hupsmsServiceIdController.dispose();
    super.dispose();
  }

  String _formatCurrency(int value) {
    return value.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]}.',
    );
  }

  Future<void> _fetchServices(OtpProviderType provider) async {
    final isHup = provider == OtpProviderType.hupsms;
    final token = isHup
        ? widget.hupsmsTokenController.text.trim()
        : widget.viotpTokenController.text.trim();
    final providerName = provider.displayName;

    if (token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Vui lòng nhập Token/API key của $providerName trước!')),
      );
      return;
    }
    setState(() => _isFetchingServices = true);
    try {
      final serviceList = await OtpService.fetchServices(provider: provider, token: token);

      if (serviceList.isNotEmpty) {
        final abbottMatches = serviceList
            .where((item) => item.name.toLowerCase().contains('abbott'))
            .toList();
        // Sắp xếp các server Abbott theo giá tăng dần (rẻ nhất lên đầu)
        abbottMatches.sort((a, b) => a.price.compareTo(b.price));

        if (abbottMatches.length == 1) {
          final abbott = abbottMatches.first;
          final id = abbott.id.toString();
          final name = abbott.displayName;
          final priceStr = abbott.price > 0 ? ' - ${_formatCurrency(abbott.price)} đ' : '';
          if (isHup) {
            _hupsmsServiceIdController.text = id;
            setState(() {
              _hupsmsServiceStatus = 'Đã chọn: $name (ID: $id$priceStr)';
            });
          } else {
            _viotpServiceIdController.text = id;
            setState(() {
              _viotpServiceStatus = 'Đã chọn: $name (ID: $id$priceStr)';
            });
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('[$providerName] Tìm thấy: $name (ID: $id$priceStr)')),
            );
          }
        } else {
          // Nếu có nhiều server Abbott hoặc không có, mở hộp thoại chọn kèm bộ lọc abbott
          if (mounted) {
            _showServicePickerInDialog(
              serviceList,
              provider,
              initialQuery: abbottMatches.isNotEmpty ? 'abbott' : '',
            );
          }
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Dữ liệu dịch vụ $providerName trống hoặc không hợp lệ!')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        final err = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi tải dịch vụ $providerName: $err')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isFetchingServices = false);
      }
    }
  }

  void _showServicePickerInDialog(
    List<OtpServiceItem> services,
    OtpProviderType provider, {
    String initialQuery = '',
  }) {
    final isHup = provider == OtpProviderType.hupsms;
    final providerName = provider.displayName;
    showDialog(
      context: context,
      builder: (ctx) {
        String query = initialQuery;
        final searchController = TextEditingController(text: initialQuery);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filtered = services.where((item) {
              final q = query.toLowerCase().trim();
              if (q.isEmpty) return true;
              return item.name.toLowerCase().contains(q) ||
                  (item.server?.toLowerCase().contains(q) ?? false) ||
                  item.id.toString().contains(q);
            }).toList();

            // Nếu tìm 'abbott', sắp xếp giá tăng dần
            if (query.toLowerCase().contains('abbott')) {
              filtered.sort((a, b) => a.price.compareTo(b.price));
            }

            final currentId = isHup
                ? int.tryParse(_hupsmsServiceIdController.text.trim())
                : int.tryParse(_viotpServiceIdController.text.trim());

            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              title: Row(
                children: [
                  const Icon(Icons.dns_rounded, color: Color(0xFF5EEAD4), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Chọn Server / Dịch vụ $providerName',
                        style: const TextStyle(color: Colors.white, fontSize: 15)),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                height: 480,
                child: Column(
                  children: [
                    TextField(
                      controller: searchController,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, size: 20),
                        suffixIcon: query.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  searchController.clear();
                                  setDialogState(() => query = '');
                                },
                              )
                            : null,
                        hintText: 'Tìm dịch vụ / server (vd: abbott, 247, 2, 3)...',
                        isDense: true,
                      ),
                      onChanged: (val) => setDialogState(() => query = val),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text('Không tìm thấy dịch vụ nào phù hợp',
                                  style: TextStyle(color: Colors.white54)),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1, color: Colors.white10),
                              itemBuilder: (context, i) {
                                final s = filtered[i];
                                final price = s.price > 0 ? '${_formatCurrency(s.price)} đ' : '';
                                final isSelected = s.id == currentId;
                                final isCheapest = i == 0 &&
                                    query.toLowerCase().contains('abbott') &&
                                    filtered.length > 1;

                                return ListTile(
                                  dense: true,
                                  selected: isSelected,
                                  selectedTileColor: const Color(0xFF5EEAD4).withValues(alpha: 0.1),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          s.displayName,
                                          style: TextStyle(
                                            color: isSelected ? const Color(0xFF5EEAD4) : Colors.white,
                                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      if (isCheapest)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
                                          ),
                                          child: const Text('RẺ NHẤT',
                                              style: TextStyle(
                                                  color: Colors.amber,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.bold)),
                                        ),
                                    ],
                                  ),
                                  subtitle: Row(
                                    children: [
                                      Text('ID: ${s.id}',
                                          style: const TextStyle(
                                              color: Colors.white54, fontSize: 11)),
                                      if (price.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Text('Giá: $price',
                                            style: const TextStyle(
                                                color: Color(0xFF5EEAD4),
                                                fontWeight: FontWeight.bold,
                                                fontSize: 11)),
                                      ],
                                      if (s.server != null && s.server!.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Text('(${s.server})',
                                            style: const TextStyle(
                                                color: Color(0xFFF0ABFC), fontSize: 11)),
                                      ],
                                    ],
                                  ),
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle_rounded,
                                          color: Color(0xFF5EEAD4), size: 20)
                                      : const Icon(Icons.chevron_right,
                                          color: Colors.white38, size: 18),
                                  onTap: () {
                                    if (isHup) {
                                      _hupsmsServiceIdController.text = s.id.toString();
                                      setState(() {
                                        _hupsmsServiceStatus = 'Đã chọn: ${s.displayName} (ID: ${s.id}${price.isNotEmpty ? ' - $price' : ''})';
                                      });
                                    } else {
                                      _viotpServiceIdController.text = s.id.toString();
                                      setState(() {
                                        _viotpServiceStatus = 'Đã chọn: ${s.displayName} (ID: ${s.id}${price.isNotEmpty ? ' - $price' : ''})';
                                      });
                                    }
                                    Navigator.pop(ctx);
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(SnackBar(
                                            content: Text(
                                                '[$providerName] Đã chọn: ${s.displayName} (ID: ${s.id})')));
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Đóng'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _applyHospitalToAll(String hospital) {
    final target = hospital.trim();
    if (target.isEmpty) return;
    setState(() {
      _selectedHospital = target;
      for (var p in _people) {
        p['hospital'] = target;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã gán "$target" cho tất cả ${_people.length} người!'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _addHospital(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    if (!_hospitals.contains(trimmed)) {
      setState(() {
        _hospitals.add(trimmed);
        _selectedHospital = trimmed;
        _newHospitalController.clear();
      });
    } else {
      setState(() {
        _selectedHospital = trimmed;
        _newHospitalController.clear();
      });
    }
  }

  void _removeHospital(String hospital) {
    if (_hospitals.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cần giữ lại ít nhất 1 bệnh viện!')),
      );
      return;
    }
    setState(() {
      _hospitals.remove(hospital);
      if (_selectedHospital == hospital) {
        _selectedHospital = _hospitals.first;
      }
    });
  }

  void _showBulkAddHospitalDialog() {
    final textController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101827),
        title: const Text('Nhập danh sách Bệnh Viện (Mỗi dòng 1 tên)',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: textController,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: 'Bệnh viện A\nBệnh viện B\n...',
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () {
              final lines = textController.text
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty);
              int count = 0;
              setState(() {
                for (var line in lines) {
                  if (!_hospitals.contains(line)) {
                    _hospitals.add(line);
                    count++;
                  }
                }
              });
              Navigator.pop(ctx);
              if (count > 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content: Text('Đã thêm $count bệnh viện vào Profile!')),
                );
              }
            },
            child: const Text('Thêm vào Profile'),
          ),
        ],
      ),
    );
  }

  void _parsePastedData() {
    final lines = _pasteController.text.split('\n');
    for (var line in lines) {
      if (line.trim().isEmpty) continue;
      final parts = line.split('-').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (parts.length >= 2) {
        final name = parts[0];
        String rawDepartment = parts[1];
        String rawRole = '';
        String rawHospital = '';
        String otherDept = '';

        final s1 = _cleanNoAccent(rawDepartment).toLowerCase();
        if ((s1 == 'khac' || s1 == 'khoa khac') && parts.length >= 4) {
          final s2Role = _cleanNoAccent(parts[2]).toLowerCase();
          final isPart2Role = s2Role == 'bs' ||
              s2Role.contains('bac si') ||
              s2Role.contains('bac sy') ||
              s2Role.contains('truong') ||
              s2Role.contains('dieu duong') ||
              s2Role.contains('y ta') ||
              s2Role.contains('duoc') ||
              kTitles.contains(_formatTitle(parts[2]));
          if (!isPart2Role) {
            otherDept = parts[2];
            rawRole = parts.length > 3 ? parts[3] : '';
            rawHospital = parts.length > 4 ? parts[4] : '';
          } else {
            rawRole = parts[2];
            rawHospital = parts.length > 3 ? parts[3] : '';
          }
        } else {
          rawRole = parts.length > 2 ? parts[2] : '';
          rawHospital = parts.length > 3 ? parts[3] : '';
        }

        String guessDept = _formatDepartment(rawDepartment);
        if (guessDept == 'Khac') {
          if (otherDept.isEmpty && s1 != 'khac' && s1 != 'khoa khac') {
            otherDept = rawDepartment;
          }
        } else if (!kDepartments.contains(guessDept)) {
          otherDept = rawDepartment;
          guessDept = 'Khac';
        }

        String guessRole = _formatTitle(rawRole);
        if (!kTitles.contains(guessRole)) guessRole = kTitles.first;

        String guessHospital =
            rawHospital.isNotEmpty ? rawHospital : _selectedHospital;
        if (!_hospitals.contains(guessHospital)) {
          _hospitals.add(guessHospital);
        }

        _people.add({
          'name': name,
          'department': guessDept,
          'otherDepartment': otherDept,
          'role': guessRole,
          'hospital': guessHospital,
        });
      }
    }
    setState(() {
      _pasteController.clear();
    });
  }

  String _cleanNoAccent(String input) {
    const vietnamese = {
      'à': 'a',
      'á': 'a',
      'ạ': 'a',
      'ả': 'a',
      'ã': 'a',
      'â': 'a',
      'ầ': 'a',
      'ấ': 'a',
      'ậ': 'a',
      'ẩ': 'a',
      'ẫ': 'a',
      'ă': 'a',
      'ằ': 'a',
      'ắ': 'a',
      'ặ': 'a',
      'ẳ': 'a',
      'ẵ': 'a',
      'è': 'e',
      'é': 'e',
      'ẹ': 'e',
      'ẻ': 'e',
      'ẽ': 'e',
      'ê': 'e',
      'ề': 'e',
      'ế': 'e',
      'ệ': 'e',
      'ể': 'e',
      'ễ': 'e',
      'ì': 'i',
      'í': 'i',
      'ị': 'i',
      'ỉ': 'i',
      'ĩ': 'i',
      'ò': 'o',
      'ó': 'o',
      'ọ': 'o',
      'ỏ': 'o',
      'õ': 'o',
      'ô': 'o',
      'ồ': 'o',
      'ố': 'o',
      'ộ': 'o',
      'ổ': 'o',
      'ỗ': 'o',
      'ơ': 'o',
      'ờ': 'o',
      'ớ': 'o',
      'ợ': 'o',
      'ở': 'o',
      'ỡ': 'o',
      'ù': 'u',
      'ú': 'u',
      'ụ': 'u',
      'ủ': 'u',
      'ũ': 'u',
      'ư': 'u',
      'ừ': 'u',
      'ứ': 'u',
      'ự': 'u',
      'ử': 'u',
      'ữ': 'u',
      'ỳ': 'y',
      'ý': 'y',
      'ỵ': 'y',
      'ỷ': 'y',
      'ỹ': 'y',
      'đ': 'd',
      'À': 'A',
      'Á': 'A',
      'Ạ': 'A',
      'Ả': 'A',
      'Ã': 'A',
      'Â': 'A',
      'Ầ': 'A',
      'Ấ': 'A',
      'Ậ': 'A',
      'Ẩ': 'A',
      'Ẫ': 'A',
      'Ă': 'A',
      'Ằ': 'A',
      'Ắ': 'A',
      'Ặ': 'A',
      'Ẳ': 'A',
      'Ẵ': 'A',
      'È': 'E',
      'É': 'E',
      'Ẹ': 'E',
      'Ẻ': 'E',
      'Ẽ': 'E',
      'Ê': 'E',
      'Ề': 'E',
      'Ế': 'E',
      'Ệ': 'E',
      'Ể': 'E',
      'Ễ': 'E',
      'Ì': 'I',
      'Í': 'I',
      'Ị': 'I',
      'Ỉ': 'I',
      'Ĩ': 'I',
      'Ò': 'O',
      'Ó': 'O',
      'Ọ': 'O',
      'Ỏ': 'O',
      'Õ': 'O',
      'Ô': 'O',
      'Ồ': 'O',
      'Ố': 'O',
      'Ộ': 'O',
      'Ổ': 'O',
      'Ỗ': 'O',
      'Ơ': 'O',
      'Ờ': 'O',
      'Ớ': 'O',
      'Ợ': 'O',
      'Ở': 'O',
      'Ỡ': 'O',
      'Ù': 'U',
      'Ú': 'U',
      'Ụ': 'U',
      'Ủ': 'U',
      'Ũ': 'U',
      'Ư': 'U',
      'Ừ': 'U',
      'Ứ': 'U',
      'Ự': 'U',
      'Ử': 'U',
      'Ữ': 'U',
      'Ỳ': 'Y',
      'Ý': 'Y',
      'Ỵ': 'Y',
      'Ỷ': 'Y',
      'Ỹ': 'Y',
      'Đ': 'D',
    };
    var out = input.trim();
    vietnamese.forEach((k, v) => out = out.replaceAll(k, v));
    return out.replaceAll(RegExp(r'\s+'), ' ');
  }

  String _titleCase(String input) {
    return input
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) =>
            w[0].toUpperCase() +
            (w.length > 1 ? w.substring(1).toLowerCase() : ''))
        .join(' ');
  }

  String _formatDepartment(String raw) {
    final s = _cleanNoAccent(raw).toLowerCase();
    if (s == 'khac' ||
        s == 'khoa khac' ||
        s == 'phong ban khac' ||
        s == 'phong khac') return 'Khac';
    for (final d in kDepartments) {
      if (_cleanNoAccent(d).toLowerCase() == s) return d;
    }
    if (s.contains('gay me')) return 'Khoa Phau Thuat Gay Me - Hoi Suc';
    if (s.contains('ngoai than kinh')) return 'Khoa Ngoai Than Kinh';
    if (s.contains('chan thuong') ||
        s.contains('chinh hinh') ||
        s.contains('bong')) return 'Khoa Chan Thuong Chinh Hinh - Bong';
    if (s.contains('ngoai tong hop')) return 'Khoa Ngoai Tong Hop';
    if (s.contains('noi tim mach')) return 'Khoa Noi Tim Mach';
    if (s.contains('noi tong hop')) return 'Khoa Noi Tong Hop';
    if (s.contains('ngoai tieu hoa')) return 'Khoa Ngoai Tieu Hoa';
    if (s.contains('noi tieu hoa')) return 'Khoa Noi Tieu Hoa';
    if (s.contains('noi than kinh')) return 'Khoa Noi Than Kinh';
    final res = _titleCase(_cleanNoAccent(raw));
    if (!res.toLowerCase().startsWith('khoa ') &&
        !res.toLowerCase().startsWith('phong ')) return 'Khoa $res';
    return res;
  }

  String _formatTitle(String raw) {
    final s = _cleanNoAccent(raw).toLowerCase().replaceAll('.', '').trim();
    if (s == 'bs' || s.contains('bac si') || s.contains('bac sy'))
      return 'Bac Sy Dieu Tri';
    if (s.contains('truong')) return 'Y Ta Truong/ Dieu Duong Truong';
    if (s == 'dd' || s.contains('dieu duong') || s.contains('y ta'))
      return 'Y ta/ Dieu duong';
    return _titleCase(_cleanNoAccent(raw));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF101827),
      surfaceTintColor: const Color(0xFF5EEAD4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 860,
          maxHeight: 720,
        ),
        child: DefaultTabController(
          length: 3,
          child: Container(
            width: double.maxFinite,
            height: 720,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  const Icon(Icons.tune_rounded,
                      color: Color(0xFF5EEAD4), size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Quản lý Cài đặt & Dữ liệu',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded,
                        size: 20, color: Colors.white60),
                    onPressed: () => Navigator.pop(context),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // TabBar chia 3 tab rõ ràng, không bị chiếm chỗ
              Container(
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: TabBar(
                  indicatorSize: TabBarIndicatorSize.tab,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  indicator: BoxDecoration(
                    color: const Color(0xFF5EEAD4),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  labelColor: const Color(0xFF06211D),
                  unselectedLabelColor: Colors.white70,
                  labelStyle:
                      const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                  unselectedLabelStyle: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w600),
                  tabs: [
                    Tab(text: 'DS (${_people.length})'),
                    const Tab(text: 'Bệnh Viện'),
                    const Tab(text: 'Cấu Hình'),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // TabBarView
              Expanded(
                child: TabBarView(
                  children: [
                    // TAB 1: DANH SÁCH NGƯỜI (TỐI ƯU TOÀN DIỆN DIỆN TÍCH)
                    _buildPeopleTab(),

                    // TAB 2: QUẢN LÝ BỆNH VIỆN & PROFILE
                    _buildHospitalsTab(),

                    // TAB 3: CẤU HÌNH VIOTP & TỰ ĐIỀN
                    _buildConfigTab(),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Footer
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Hủy'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(context, {
                      'people': _people,
                      'enabled': _enabled,
                      'delays': _delays,
                      'hospitals': _hospitals,
                      'selectedHospital': _selectedHospital,
                      'otpTimeout': _otpTimeout,
                      'otpProvider': _selectedProvider,
                      'viotpServiceId':
                          int.tryParse(_viotpServiceIdController.text.trim()),
                      'hupsmsServiceId':
                          int.tryParse(_hupsmsServiceIdController.text.trim()),
                      'eventUrl': _eventUrl,
                      'screenshotFolder': _screenshotFolder,
                    }),
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: const Text('Lưu Thay Đổi'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

  Widget _buildPeopleTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Khối dán danh sách compact
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.04),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withOpacity(0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _pasteController,
                minLines: 1,
                maxLines: 2,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.paste_rounded, size: 18),
                  labelText: 'Dán danh sách NOIDUNGDIEN',
                  hintText: 'VD: Họ tên - Khoa - Chức danh [- Bệnh viện]',
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 36,
                child: FilledButton.icon(
                  onPressed: _parsePastedData,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.add_task_rounded, size: 16),
                  label: const Text(
                    'Phân tích & Thêm vào DS',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          _people.add({
                            'name': '',
                            'department': kDepartments.first,
                            'otherDepartment': '',
                            'role': kTitles.first,
                            'hospital': _selectedHospital,
                          });
                        });
                      },
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                      label: const Text('+ Thêm người',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                  if (_people.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          setState(() => _people.clear());
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Đã xóa toàn bộ danh sách!')),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.delete_sweep_rounded, size: 16),
                        label: const Text('Xóa hết',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Danh sách người tham gia (Chiếm trọn vẹn toàn bộ diện tích còn lại)
        Expanded(
          child: _people.isEmpty
              ? Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.group_off_rounded,
                          size: 40, color: Colors.white.withOpacity(0.3)),
                      const SizedBox(height: 8),
                      const Text(
                        'Chưa có người nào trong danh sách',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Dán nội dung vào ô trên và bấm "Phân tích & Thêm"',
                        style: TextStyle(
                            fontSize: 11, color: Colors.white.withOpacity(0.4)),
                      ),
                    ],
                  ),
                )
              : Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white.withOpacity(0.1)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ListView.builder(
                    padding: const EdgeInsets.all(6),
                    itemCount: _people.length,
                    itemBuilder: (context, index) {
                      final p = _people[index];
                      final currentHosp = (p['hospital'] != null &&
                              _hospitals.contains(p['hospital']!.trim()))
                          ? p['hospital']!.trim()
                          : _selectedHospital;

                      return Card(
                        color: Colors.white.withOpacity(0.04),
                        margin: const EdgeInsets.only(bottom: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                              color: Colors.white.withOpacity(0.07)),
                        ),
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Dòng 1: STT + Tên người + Xóa
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 10,
                                    backgroundColor: const Color(0xFF5EEAD4),
                                    foregroundColor: const Color(0xFF06211D),
                                    child: Text('${index + 1}',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w900,
                                            fontSize: 9.5)),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: p['name'],
                                      onChanged: (val) => p['name'] = val,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        hintText: 'Họ và Tên...',
                                        contentPadding: EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        color: Colors.redAccent, size: 18),
                                    onPressed: () =>
                                        setState(() => _people.removeAt(index)),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 28, minHeight: 28),
                                  )
                                ],
                              ),
                              const SizedBox(height: 5),
                              // Dòng 2: Khoa + Chức Danh (Ngang nhau gọn gàng)
                              Row(
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: DropdownButtonFormField<String>(
                                      value:
                                          kDepartments.contains(p['department'])
                                              ? p['department']
                                              : kDepartments.first,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        labelText: 'Khoa',
                                        contentPadding: EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                      ),
                                      style: const TextStyle(
                                          fontSize: 11, color: Colors.white),
                                      items: kDepartments
                                          .map((d) => DropdownMenuItem(
                                              value: d,
                                              child: Text(d,
                                                  style: const TextStyle(
                                                      fontSize: 11),
                                                  overflow:
                                                      TextOverflow.ellipsis)))
                                          .toList(),
                                      onChanged: (val) => setState(
                                          () => p['department'] = val!),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    flex: 4,
                                    child: DropdownButtonFormField<String>(
                                      value: kTitles.contains(p['role'])
                                          ? p['role']
                                          : kTitles.first,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        labelText: 'Chức Danh',
                                        contentPadding: EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                      ),
                                      style: const TextStyle(
                                          fontSize: 11, color: Colors.white),
                                      items: kTitles
                                          .map((t) => DropdownMenuItem(
                                              value: t,
                                              child: Text(t,
                                                  style: const TextStyle(
                                                      fontSize: 11),
                                                  overflow:
                                                      TextOverflow.ellipsis)))
                                          .toList(),
                                      onChanged: (val) =>
                                          setState(() => p['role'] = val!),
                                    ),
                                  ),
                                ],
                              ),
                              if (p['department'] == 'Khac') ...[
                                const SizedBox(height: 5),
                                TextFormField(
                                  key: ValueKey('other_dept_$index'),
                                  initialValue: p['otherDepartment'] ?? '',
                                  onChanged: (val) =>
                                      p['otherDepartment'] = val,
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.white),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: 'Phòng ban(Khác)',
                                    labelStyle: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF5EEAD4),
                                        fontWeight: FontWeight.bold),
                                    hintText:
                                        'Nhập phòng ban khác (VD: Khoa nhi)...',
                                    hintStyle: TextStyle(
                                        fontSize: 10.5,
                                        color: Colors.white.withOpacity(0.35)),
                                    prefixIcon: const Icon(
                                        Icons.edit_note_rounded,
                                        size: 16,
                                        color: Color(0xFF5EEAD4)),
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 6),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 5),
                              // Dòng 3: Bệnh Viện
                              DropdownButtonFormField<String>(
                                value: currentHosp,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  labelText: 'Bệnh Viện',
                                  prefixIcon: Icon(
                                      Icons.local_hospital_outlined,
                                      size: 14),
                                  contentPadding: EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 6),
                                ),
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.white),
                                items: _hospitals
                                    .map((h) => DropdownMenuItem(
                                        value: h,
                                        child: Text(h,
                                            style:
                                                const TextStyle(fontSize: 11),
                                            overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => p['hospital'] = val);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildHospitalsTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Bệnh viện chung / mặc định',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF5EEAD4)),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _hospitals.contains(_selectedHospital)
                      ? _selectedHospital
                      : _hospitals.first,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Chọn Bệnh viện mặc định',
                    isDense: true,
                  ),
                  items: _hospitals
                      .map((h) => DropdownMenuItem(
                            value: h,
                            child: Text(h,
                                style: const TextStyle(fontSize: 12),
                                overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedHospital = val);
                    }
                  },
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: _people.isEmpty
                      ? null
                      : () => _applyHospitalToAll(_selectedHospital),
                  icon: const Icon(Icons.done_all_rounded, size: 16),
                  label: Text(
                    'Gán BV này cho TẤT CẢ ${_people.length} người',
                    style: const TextStyle(
                        fontSize: 11.5, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Danh sách Profile Bệnh viện lưu trong app
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bookmark_outline_rounded,
                        size: 16, color: Color(0xFF5EEAD4)),
                    const SizedBox(width: 6),
                    const Text(
                      'Danh sách Bệnh viện trong Profile:',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.white),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _showBulkAddHospitalDialog,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.playlist_add_rounded, size: 15),
                      label: const Text('Nhập nhiều',
                          style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 180),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    itemCount: _hospitals.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (context, idx) {
                      final h = _hospitals[idx];
                      final isSel = h == _selectedHospital;
                      return ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        leading: Icon(
                          isSel
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          size: 16,
                          color:
                              isSel ? const Color(0xFF5EEAD4) : Colors.white38,
                        ),
                        title: Text(
                          h,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight:
                                isSel ? FontWeight.bold : FontWeight.normal,
                            color:
                                isSel ? const Color(0xFF5EEAD4) : Colors.white,
                          ),
                        ),
                        trailing: _hospitals.length > 1
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded,
                                    size: 15, color: Colors.white38),
                                onPressed: () => _removeHospital(h),
                              )
                            : null,
                        onTap: () {
                          setState(() => _selectedHospital = h);
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _newHospitalController,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          labelText: 'Thêm BV vào Profile',
                          hintText: 'Nhập tên BV mới...',
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        onSubmitted: _addHospital,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () =>
                          _addHospital(_newHospitalController.text),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Text('Thêm'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Map<String, dynamic> _buildFullConfigMap() {
    return {
      'app': 'abbott_helper',
      'version': '1.6.5',
      'exported_at': DateTime.now().toIso8601String(),
      'selected_otp_provider': _selectedProvider.id,
      'viotp_token': widget.viotpTokenController.text.trim(),
      'viotp_service_id': int.tryParse(_viotpServiceIdController.text.trim()),
      'hupsms_token': widget.hupsmsTokenController.text.trim(),
      'hupsms_service_id': int.tryParse(_hupsmsServiceIdController.text.trim()),
      'otp_timeout_seconds': _otpTimeout,
      'event_url': _eventUrl,
      'screenshot_save_folder': _screenshotFolder,
      'default_hospital': _selectedHospital,
      'hospital_list': _hospitals,
      'people_data': _people,
      'fill_settings': {
        'enabled': _enabled,
        'delays': _delays,
      },
    };
  }

  bool _applyFullConfigJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        throw Exception('Định dạng JSON không hợp lệ.');
      }
      final map = Map<String, dynamic>.from(decoded);
      setState(() {
        if (map['selected_otp_provider'] != null) {
          _selectedProvider =
              OtpProviderType.fromString(map['selected_otp_provider'].toString());
        }
        if (map.containsKey('viotp_token') && map['viotp_token'] != null) {
          widget.viotpTokenController.text = map['viotp_token'].toString();
        }
        if (map.containsKey('viotp_service_id')) {
          final v = map['viotp_service_id'];
          _viotpServiceIdController.text = v != null ? v.toString() : '';
        }
        if (map.containsKey('hupsms_token') && map['hupsms_token'] != null) {
          widget.hupsmsTokenController.text = map['hupsms_token'].toString();
        }
        if (map.containsKey('hupsms_service_id')) {
          final v = map['hupsms_service_id'];
          _hupsmsServiceIdController.text = v != null ? v.toString() : '';
        }
        if (map['otp_timeout_seconds'] != null) {
          final t = int.tryParse(map['otp_timeout_seconds'].toString());
          if (t != null && [60, 90, 120].contains(t)) {
            _otpTimeout = t;
          }
        }
        if (map['event_url'] != null &&
            map['event_url'].toString().trim().isNotEmpty) {
          _eventUrl = map['event_url'].toString().trim();
        }
        if (map['screenshot_save_folder'] != null &&
            map['screenshot_save_folder'].toString().trim().isNotEmpty) {
          _screenshotFolder = map['screenshot_save_folder'].toString().trim();
        }
        if (map['hospital_list'] is List) {
          final list = (map['hospital_list'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
          if (list.isNotEmpty) {
            _hospitals = list;
          }
        }
        if (map['default_hospital'] != null &&
            map['default_hospital'].toString().trim().isNotEmpty) {
          final h = map['default_hospital'].toString().trim();
          _selectedHospital = h;
          if (!_hospitals.contains(h)) {
            _hospitals.insert(0, h);
          }
        }
        if (map['people_data'] is List) {
          _people = (map['people_data'] as List).whereType<Map>().map((e) {
            final m = e.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
            if ((m['hospital'] ?? '').isEmpty) {
              m['hospital'] = _selectedHospital;
            }
            m['otherDepartment'] ??= '';
            return m;
          }).toList();
        }
        if (map['fill_settings'] is Map) {
          final fs = Map<String, dynamic>.from(map['fill_settings']);
          if (fs['enabled'] is Map) {
            final en = Map<String, dynamic>.from(fs['enabled']);
            en.forEach((k, v) => _enabled[k] = v == true);
          }
          if (fs['delays'] is Map) {
            final dl = Map<String, dynamic>.from(fs['delays']);
            dl.forEach((k, v) {
              final numVal = int.tryParse(v.toString());
              if (numVal != null) {
                _delays[k] = numVal.clamp(0, 10000).toInt();
              }
            });
          }
        }
        _configReloadVersion++;
      });
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi nhập cấu hình: $e')),
        );
      }
      return false;
    }
  }

  Future<void> _exportConfigToFile() async {
    final prettyJson =
        const JsonEncoder.withIndent('  ').convert(_buildFullConfigMap());
    if (Platform.isWindows) {
      final path = await AutoPilotUtils.pickSaveJsonFileWindows(
        defaultFileName:
            'abbott_config_${DateTime.now().year}${DateTime.now().month.toString().padLeft(2, '0')}${DateTime.now().day.toString().padLeft(2, '0')}.json',
      );
      if (path == null) return;
      try {
        await File(path).writeAsString(prettyJson, encoding: utf8, flush: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Đã xuất toàn bộ cấu hình ra: $path')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Lỗi lưu file cấu hình: $e')),
          );
        }
      }
    } else {
      await Clipboard.setData(ClipboardData(text: prettyJson));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Đã copy toàn bộ cấu hình JSON vào bộ nhớ tạm! Bạn có thể dán lưu ra file/Zalo.'),
          ),
        );
      }
    }
  }

  Future<void> _importConfigFromFile() async {
    if (Platform.isWindows) {
      final path = await AutoPilotUtils.pickOpenJsonFileWindows();
      if (path == null) return;
      try {
        final content = await File(path).readAsString(encoding: utf8);
        if (_applyFullConfigJson(content) && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Đã nhập cấu hình thành công (${_people.length} người, ${_hospitals.length} BV). Bấm "Lưu Thay Đổi" để áp dụng!'),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Lỗi đọc file cấu hình: $e')),
          );
        }
      }
    } else {
      await _pasteConfigJson();
    }
  }

  Future<void> _copyConfigJson() async {
    final prettyJson =
        const JsonEncoder.withIndent('  ').convert(_buildFullConfigMap());
    await Clipboard.setData(ClipboardData(text: prettyJson));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã copy toàn bộ cấu hình JSON vào Clipboard!'),
        ),
      );
    }
  }

  Future<void> _pasteConfigJson() async {
    final ctrl = TextEditingController();
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (clip?.text != null && clip!.text!.trim().startsWith('{')) {
      ctrl.text = clip.text!.trim();
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101827),
        title: const Text('Dán JSON cấu hình để nhập',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            style: const TextStyle(fontSize: 11.5),
            decoration: const InputDecoration(
              hintText: 'Dán nội dung JSON cấu hình vào đây...',
              isDense: true,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Nhập cấu hình'),
          ),
        ],
      ),
    );
    if (confirmed == true && ctrl.text.trim().isNotEmpty) {
      if (_applyFullConfigJson(ctrl.text.trim()) && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Đã nhập cấu hình (${_people.length} người, ${_hospitals.length} BV). Bấm "Lưu Thay Đổi" để lưu!'),
          ),
        );
      }
    }
    ctrl.dispose();
  }

  Widget _buildConfigTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 0. XUẤT / NHẬP TOÀN BỘ CẤU HÌNH (FORM, DS NGƯỜI, BV, API, TOKEN, URL)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF5EEAD4).withValues(alpha: 0.12),
                  const Color(0xFF38BDF8).withValues(alpha: 0.08),
                ],
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: const Color(0xFF5EEAD4).withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.import_export_rounded,
                        color: Color(0xFF5EEAD4), size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Xuất / Nhập toàn bộ cấu hình (Form, DS Người, BV, API, Token...)',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF5EEAD4)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _exportConfigToFile,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: Text(
                        Platform.isWindows
                            ? 'Xuất file (.json)'
                            : 'Xuất cấu hình',
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _importConfigFromFile,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: Text(
                        Platform.isWindows
                            ? 'Nhập file (.json)'
                            : 'Nhập cấu hình',
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyConfigJson,
                      icon: const Icon(Icons.copy_all_rounded, size: 15),
                      label: const Text('Copy JSON',
                          style: TextStyle(fontSize: 11.5)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _pasteConfigJson,
                      icon: const Icon(Icons.paste_rounded, size: 15),
                      label: const Text('Dán JSON',
                          style: TextStyle(fontSize: 11.5)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 1. CHỌN NHÀ CUNG CẤP OTP MẶC ĐỊNH
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.swap_horiz_rounded,
                        color: Color(0xFF5EEAD4), size: 18),
                    SizedBox(width: 8),
                    Text(
                      'Nguồn OTP mặc định',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF5EEAD4)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SegmentedButton<OtpProviderType>(
                  segments: const [
                    ButtonSegment(
                      value: OtpProviderType.viotp,
                      label: Text('ViOTP'),
                      icon: Icon(Icons.flash_on_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: OtpProviderType.hupsms,
                      label: Text('HupSMS'),
                      icon: Icon(Icons.bolt_rounded, size: 16),
                    ),
                  ],
                  selected: {_selectedProvider},
                  onSelectionChanged: (set) {
                    setState(() => _selectedProvider = set.first);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. CẤU HÌNH VIOTP
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _selectedProvider == OtpProviderType.viotp
                    ? const Color(0xFF5EEAD4).withValues(alpha: 0.4)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.sim_card_outlined,
                        size: 16, color: Color(0xFF5EEAD4)),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'Cấu hình ViOTP (api.viotp.net)',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF5EEAD4)),
                      ),
                    ),
                    if (_selectedProvider == OtpProviderType.viotp)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF5EEAD4).withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('ĐANG DÙNG',
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF5EEAD4))),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: widget.viotpTokenController,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.vpn_key_rounded),
                    labelText: 'ViOTP Token (Bearer)',
                    hintText: 'Nhập token 32 ký tự lấy từ viotp.net',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _viotpServiceIdController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.hub_rounded, size: 20),
                          labelText: 'ViOTP Service ID',
                          hintText: 'Để trống để tự dò "Abbott"',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _isFetchingServices
                          ? null
                          : () => _fetchServices(OtpProviderType.viotp),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(40, 44),
                      ),
                      child: _isFetchingServices
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Row(
                              children: [
                                Icon(Icons.sync_rounded, size: 16),
                                SizedBox(width: 4),
                                Text('Dò ViOTP',
                                    style: TextStyle(fontSize: 12)),
                              ],
                            ),
                    ),
                  ],
                ),
                if (_viotpServiceStatus.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    _viotpServiceStatus,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF5EEAD4),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3. CẤU HÌNH HUPSMS
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _selectedProvider == OtpProviderType.hupsms
                    ? const Color(0xFFF0ABFC).withValues(alpha: 0.4)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bolt_rounded,
                        size: 16, color: Color(0xFFF0ABFC)),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'Cấu hình HupSMS (hupsms.com)',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFF0ABFC)),
                      ),
                    ),
                    if (_selectedProvider == OtpProviderType.hupsms)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0ABFC).withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('ĐANG DÙNG',
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFFF0ABFC))),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: widget.hupsmsTokenController,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.key_rounded),
                    labelText: 'HupSMS API Key',
                    hintText: 'Nhập API key lấy từ hupsms.com',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _hupsmsServiceIdController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.hub_rounded, size: 20),
                          labelText: 'HupSMS Service ID',
                          hintText: 'Để trống để tự dò "Abbott"',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _isFetchingServices
                          ? null
                          : () => _fetchServices(OtpProviderType.hupsms),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(40, 44),
                      ),
                      child: _isFetchingServices
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Row(
                              children: [
                                Icon(Icons.sync_rounded, size: 16),
                                SizedBox(width: 4),
                                Text('Dò HupSMS',
                                    style: TextStyle(fontSize: 12)),
                              ],
                            ),
                    ),
                  ],
                ),
                if (_hupsmsServiceStatus.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    _hupsmsServiceStatus,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFFF0ABFC),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 4. THỜI GIAN CHỜ OTP
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: DropdownButtonFormField<int>(
              initialValue:
                  [60, 90, 120].contains(_otpTimeout) ? _otpTimeout : 60,
              isExpanded: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.timer_outlined, size: 20),
                labelText: 'Thời gian chờ OTP (giây)',
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                    value: 60,
                    child: Text('60 giây (Mặc định - Chuẩn Abbott)')),
                DropdownMenuItem(value: 90, child: Text('90 giây')),
                DropdownMenuItem(
                    value: 120, child: Text('120 giây (2 phút)')),
              ],
              onChanged: (val) {
                if (val != null) setState(() => _otpTimeout = val);
              },
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Cấu hình trường tự điền & Độ trễ',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF5EEAD4)),
                ),
                const SizedBox(height: 8),
                ..._fieldLabels.entries.map((entry) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Switch(
                            value: _enabled[entry.key] ?? true,
                            onChanged: (value) =>
                                setState(() => _enabled[entry.key] = value),
                          ),
                          Expanded(
                              child: Text(entry.value,
                                  style: const TextStyle(fontSize: 12))),
                          SizedBox(
                            width: 82,
                            child: TextFormField(
                              key: ValueKey('delay_${entry.key}_$_configReloadVersion'),
                              initialValue: '${_delays[entry.key] ?? 700}',
                              enabled: _enabled[entry.key] ?? true,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: const InputDecoration(
                                isDense: true,
                                suffixText: 'ms',
                                contentPadding: EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 8),
                              ),
                              onChanged: (value) => _delays[entry.key] =
                                  (int.tryParse(value) ?? 0)
                                      .clamp(0, 10000)
                                      .toInt(),
                            ),
                          ),
                        ],
                      ),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
