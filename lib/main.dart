import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show Platform, HttpHeaders, HttpClient, HttpClientRequest, HttpClientResponse;

import 'package:appsflyer_sdk/appsflyer_sdk.dart' as appsflyer_core;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show
    MethodChannel,
    SystemChrome,
    SystemUiOverlayStyle,
    MethodCall,
    VoidCallback;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uarassistend/pushaura.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz_zone;

import 'AppAUApp.dart';

// ============================================================================
// Константы
// ============================================================================

const String auraLoadedOnceKey = 'loaded_once';
const String auraStatEndpoint = 'https://data.paura.life/stat';
const String auraCachedFcmKey = 'cached_fcm';
const String auraCachedDeepKey = 'cached_deep_push_uri';

const Set<String> kBankSchemes = {
  'td',
  'rbc',
  'cibc',
  'scotiabank',
  'bmo',
  'bmodigitalbanking',
  'desjardins',
  'tangerine',
  'nationalbank',
  'simplii',
  'dominotoronto',
};

const Set<String> kBankDomains = {
  'td.com',
  'tdcanadatrust.com',
  'easyweb.td.com',
  'rbc.com',
  'royalbank.com',
  'online.royalbank.com',
  'cibc.com',
  'cibc.ca',
  'online.cibc.com',
  'scotiabank.com',
  'scotiaonline.scotiabank.com',
  'bmo.com',
  'bmo.ca',
  'bmodigitalbanking.com',
  'desjardins.com',
  'tangerine.ca',
  'nbc.ca',
  'nationalbank.ca',
  'simplii.com',
  'simplii.ca',
  'dominotoronto.com',
  'dominobank.com',
};

// ============================================================================
// Лёгкие сервисы
// ============================================================================

class AuraLoggerService {
  static final AuraLoggerService sharedInstance =
  AuraLoggerService._internalConstructor();

  AuraLoggerService._internalConstructor();

  factory AuraLoggerService() => sharedInstance;

  final Connectivity auraConnectivity = Connectivity();

  void auraLogInfo(Object message) => print('[I] $message');
  void auraLogWarn(Object message) => print('[W] $message');
  void auraLogError(Object message) => print('[E] $message');
}

class AuraNetworkService {
  final AuraLoggerService auraLogger = AuraLoggerService();

  Future<void> auraPostJson(
      String url,
      Map<String, dynamic> data,
      ) async {
    try {
      await http.post(
        Uri.parse(url),
        headers: <String, String>{'Content-Type': 'application/json'},
        body: jsonEncode(data),
      );
    } catch (error) {
      auraLogger.auraLogError('postJson error: $error');
    }
  }
}

// ============================================================================
// Профиль устройства
// ============================================================================

class AuraDeviceProfile {
  String? auraDeviceId;
  String? auraSessionId = '';
  String? auraPlatformName;
  String? auraOsVersion;
  String? auraAppVersion;
  String? auraLanguageCode;
  String? auraTimezoneName;
  bool auraPushEnabled = false;

  bool auraSafeAreaEnabled = false;
  String? auraSafeAreaColor;

  String? auraBaseUserAgent;

  Map<String, dynamic>? auraLastPushData;

  // НОВОЕ: savels из сервера
  Map<String, dynamic>? auraSavels;

  Future<void> auraInitialize() async {
    final DeviceInfoPlugin auraDeviceInfoPlugin = DeviceInfoPlugin();

    if (Platform.isAndroid) {
      final AndroidDeviceInfo auraAndroidInfo =
      await auraDeviceInfoPlugin.androidInfo;
      auraDeviceId = auraAndroidInfo.id;
      auraPlatformName = 'android';
      auraOsVersion = auraAndroidInfo.version.release;
    } else if (Platform.isIOS) {
      final IosDeviceInfo auraIosInfo = await auraDeviceInfoPlugin.iosInfo;
      auraDeviceId = auraIosInfo.identifierForVendor;
      auraPlatformName = 'ios';
      auraOsVersion = auraIosInfo.systemVersion;
    }

    final PackageInfo auraPackageInfo = await PackageInfo.fromPlatform();
    auraAppVersion = auraPackageInfo.version;
    auraLanguageCode = Platform.localeName.split('_').first;
    auraTimezoneName = tz_zone.local.name;
    auraSessionId = 'test-${DateTime.now().millisecondsSinceEpoch}';
  }

  Map<String, dynamic> auraToMap({String? fcmToken}) => <String, dynamic>{
    'fcm_token': fcmToken ?? 'missing_token',
    'device_id': auraDeviceId ?? 'missing_id',
    'app_name': 'paura',
    'instance_id': auraSessionId ?? 'missing_session',
    'platform': auraPlatformName ?? 'missing_system',
    'os_version': auraOsVersion ?? 'missing_build',
    'app_version': auraAppVersion ?? 'missing_app',
    'language': auraLanguageCode ?? 'en',
    'timezone': auraTimezoneName ?? 'UTC',
    'push_enabled': auraPushEnabled,
    'safe_area_native': auraSafeAreaEnabled,
    'useragent': auraBaseUserAgent ?? 'unknown_useragent',
    // НОВОЕ: пишем savels прямо в app_data
    'savels': auraSavels ?? <String, dynamic>{},
    'fpscashier': 'true',
  };
}

// ============================================================================
// AppsFlyer Spy
// ============================================================================

class AuraAnalyticsSpyService {
  appsflyer_core.AppsFlyerOptions? auraAppsFlyerOptions;
  appsflyer_core.AppsflyerSdk? auraAppsFlyerSdk;

  String auraAppsFlyerUid = '';
  String auraAppsFlyerData = '';

  Map<String, dynamic>? auraAppsFlyerOneLinkData;

  void auraStartTracking({VoidCallback? onUpdate}) {
    final appsflyer_core.AppsFlyerOptions auraConfig =
    appsflyer_core.AppsFlyerOptions(
      afDevKey: 'qsBLmy7dAXDQhowM8V3ca4',
      appId: '6762006586',
      showDebug: true,
      timeToWaitForATTUserAuthorization: 0,
    );

    auraAppsFlyerOptions = auraConfig;
    auraAppsFlyerSdk = appsflyer_core.AppsflyerSdk(auraConfig);

    auraAppsFlyerSdk?.initSdk(
      registerConversionDataCallback: true,
      registerOnAppOpenAttributionCallback: true,
      registerOnDeepLinkingCallback: true,
    );

    auraAppsFlyerSdk?.startSDK(
      onSuccess: () =>
          AuraLoggerService().auraLogInfo('RetroCarAnalyticsSpy started'),
      onError: (int code, String msg) =>
          AuraLoggerService().auraLogError('RetroCarAnalyticsSpy error $code: $msg'),
    );

    auraAppsFlyerSdk?.onInstallConversionData((dynamic value) {
      auraAppsFlyerData = value.toString();
      onUpdate?.call();
    });

    auraAppsFlyerSdk?.getAppsFlyerUID().then((dynamic value) {
      auraAppsFlyerUid = value.toString();
      onUpdate?.call();
    });
  }

  void auraSetOneLinkData(Map<String, dynamic> data) {
    auraAppsFlyerOneLinkData = data;
    AuraLoggerService()
        .auraLogInfo('AuraAnalyticsSpyService: OneLink data updated: $data');
  }
}

// ============================================================================
// FCM фон
// ============================================================================

@pragma('vm:entry-point')
Future<void> auraFcmBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();

  AuraLoggerService().auraLogInfo('bg-fcm: ${message.messageId}');
  AuraLoggerService().auraLogInfo('bg-data: ${message.data}');

  final dynamic auraLink = message.data['uri'];
  if (auraLink != null) {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      await auraPrefs.setString(
        auraCachedDeepKey,
        auraLink.toString(),
      );
    } catch (e) {
      AuraLoggerService().auraLogError('bg-fcm save deep failed: $e');
    }
  }
}

// ============================================================================
// FCM Bridge — токен
// ============================================================================

class AuraFcmBridge {
  final AuraLoggerService auraLogger = AuraLoggerService();

  static const MethodChannel _tokenChannel =
  MethodChannel('com.example.fcm/token');

  String? auraToken;
  final List<void Function(String)> auraTokenWaiters =
  <void Function(String)>[];

  String? get auraFcmToken => auraToken;

  Timer? _requestTimer;
  int _requestAttempts = 0;
  final int _maxAttempts = 10;

  AuraFcmBridge() {
    _tokenChannel.setMethodCallHandler((MethodCall auraCall) async {
      if (auraCall.method == 'setToken') {
        final String auraTokenString = auraCall.arguments as String;
        auraLogger.auraLogInfo(
            'AuraFcmBridge: got token from native channel = $auraTokenString');
        if (auraTokenString.isNotEmpty) {
          auraSetToken(auraTokenString);
        }
      }
    });

    auraRestoreToken();
    _requestNativeToken();
    _startRequestTimer();
  }

  Future<void> _requestNativeToken() async {
    try {
      auraLogger.auraLogInfo('AuraFcmBridge: request native getToken()');
      final String? token =
      await _tokenChannel.invokeMethod<String>('getToken');
      if (token != null && token.isNotEmpty) {
        auraLogger
            .auraLogInfo('AuraFcmBridge: native getToken() returns $token');
        auraSetToken(token);
      } else {
        auraLogger.auraLogWarn(
            'AuraFcmBridge: native getToken() returned empty');
      }
    } catch (e) {
      auraLogger.auraLogWarn('AuraFcmBridge: getToken invoke error: $e');
    }
  }

  void _startRequestTimer() {
    _requestTimer?.cancel();
    _requestAttempts = 0;

    _requestTimer = Timer.periodic(const Duration(seconds: 5), (Timer t) async {
      if ((auraToken ?? '').isNotEmpty) {
        auraLogger.auraLogInfo(
            'AuraFcmBridge: token already set, stop request timer');
        t.cancel();
        return;
      }

      if (_requestAttempts >= _maxAttempts) {
        auraLogger
            .auraLogWarn('AuraFcmBridge: max getToken attempts reached, stop timer');
        t.cancel();
        return;
      }

      _requestAttempts++;
      auraLogger
          .auraLogInfo('AuraFcmBridge: retry getToken() attempt #$_requestAttempts');
      await _requestNativeToken();
    });
  }

  Future<void> auraRestoreToken() async {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      final String? auraCachedToken =
      auraPrefs.getString(auraCachedFcmKey);
      if (auraCachedToken != null && auraCachedToken.isNotEmpty) {
        auraLogger.auraLogInfo(
            'AuraFcmBridge: restored cached token = $auraCachedToken');
        auraSetToken(auraCachedToken, notify: false);
      }
    } catch (e) {
      auraLogger.auraLogError('auraRestoreToken error: $e');
    }
  }

  Future<void> auraPersistToken(String newToken) async {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      await auraPrefs.setString(auraCachedFcmKey, newToken);
    } catch (e) {
      auraLogger.auraLogError('auraPersistToken error: $e');
    }
  }

  void auraSetToken(
      String newToken, {
        bool notify = true,
      }) {
    auraToken = newToken;
    auraPersistToken(newToken);

    if (notify) {
      for (final void Function(String) auraCallback
      in List<void Function(String)>.from(auraTokenWaiters)) {
        try {
          auraCallback(newToken);
        } catch (error) {
          auraLogger.auraLogWarn('fcm waiter error: $error');
        }
      }
      auraTokenWaiters.clear();
    }
  }

  Future<void> auraWaitForToken(
      Function(String token) auraOnToken,
      ) async {
    try {
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      if ((auraToken ?? '').isNotEmpty) {
        auraOnToken(auraToken!);
        return;
      }

      auraTokenWaiters.add(auraOnToken);
    } catch (error) {
      auraLogger.auraLogError('auraWaitForToken error: $error');
    }
  }

  void dispose() {
    _requestTimer?.cancel();
  }
}

// ============================================================================
// AuraLoader — новый лоадер (две буквы, синяя и белая, пульсация)
// ============================================================================

class AuraLoader extends StatefulWidget {
  const AuraLoader({Key? key}) : super(key: key);

  @override
  State<AuraLoader> createState() => _AuraLoaderState();
}

class _AuraLoaderState extends State<AuraLoader>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleA;
  late Animation<double> _scaleB;
  late Animation<double> _opacityA;
  late Animation<double> _opacityB;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    _scaleA = Tween<double>(begin: 0.9, end: 1.1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
    _scaleB = Tween<double>(begin: 1.1, end: 0.9).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );

    _opacityA = Tween<double>(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
    _opacityB = Tween<double>(begin: 1.0, end: 0.6).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildLetter({
    required String letter,
    required Color color,
    required Animation<double> scale,
    required Animation<double> opacity,
  }) {
    return ScaleTransition(
      scale: scale,
      child: FadeTransition(
        opacity: opacity,
        child: Text(
          letter,
          style: TextStyle(
            fontSize: 64,
            fontWeight: FontWeight.w700,
            color: color,
            letterSpacing: 2,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Чёрный фон ожидается снаружи (Scaffold), здесь только аурный логотип
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Stack(
          alignment: Alignment.center,
          children: [
            // Лёгкая «волна» вокруг букв
            Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color:
                  Colors.white.withOpacity(0.08 + 0.12 * _controller.value),
                  width: 2,
                ),
              ),
            ),
            Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.blue
                      .withOpacity(0.05 + 0.15 * (1 - _controller.value)),
                  width: 2,
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildLetter(
                  letter: 'A',
                  color: Colors.blueAccent,
                  scale: _scaleA,
                  opacity: _opacityA,
                ),
                const SizedBox(width: 8),
                _buildLetter(
                  letter: 'A',
                  color: Colors.white,
                  scale: _scaleB,
                  opacity: _opacityB,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

// ============================================================================
// Splash / Hall
// ============================================================================

class AuraHall extends StatefulWidget {
  const AuraHall({Key? key}) : super(key: key);

  @override
  State<AuraHall> createState() => _AuraHallState();
}

class _AuraHallState extends State<AuraHall> {
  final AuraFcmBridge auraFcmBridgeInstance = AuraFcmBridge();
  bool auraNavigatedOnce = false;
  Timer? auraFallbackTimer;

  @override
  void initState() {
    super.initState();

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.black,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ));

    auraFcmBridgeInstance.auraWaitForToken((String auraToken) {
      auraGoToHarbor(auraToken);
    });

    auraFallbackTimer = Timer(
      const Duration(seconds: 8),
          () => auraGoToHarbor(''),
    );
  }

  void auraGoToHarbor(String auraSignal) {
    if (auraNavigatedOnce) return;
    auraNavigatedOnce = true;
    auraFallbackTimer?.cancel();

    Navigator.pushReplacement(
      context,
      MaterialPageRoute<Widget>(
        builder: (BuildContext context) => AuraHarbor(auraSignal: auraSignal),
      ),
    );
  }

  @override
  void dispose() {
    auraFallbackTimer?.cancel();
    auraFcmBridgeInstance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Center(
          child: AuraLoader(),
        ),
      ),
    );
  }
}

// ============================================================================
// ViewModel + Courier
// ============================================================================

class AuraBosunViewModel {
  final AuraDeviceProfile auraDeviceProfileInstance;
  final AuraAnalyticsSpyService auraAnalyticsSpyInstance;

  AuraBosunViewModel({
    required this.auraDeviceProfileInstance,
    required this.auraAnalyticsSpyInstance,
  });

  Map<String, dynamic> auraDeviceMap(String? fcmToken) =>
      auraDeviceProfileInstance.auraToMap(fcmToken: fcmToken);

  Map<String, dynamic> auraAppsFlyerPayload(
      String? token, {
        String? deepLink,
      }) {
    final Map<String, dynamic> onelinkData =
        auraAnalyticsSpyInstance.auraAppsFlyerOneLinkData ??
            <String, dynamic>{};

    return <String, dynamic>{
      'content': <String, dynamic>{
        'af_data': auraAnalyticsSpyInstance.auraAppsFlyerData,
        'af_id': auraAnalyticsSpyInstance.auraAppsFlyerUid,
        'fb_app_name': 'paura',
        'app_name': 'paura',
        'onelink': onelinkData,
        'bundle_identifier': 'com.auraassits.dayaura.uarassistend',
        'app_version': '1.4.0',
        'apple_id': '6762006586',
        'fcm_token': token ?? 'no_token',
        'device_id': auraDeviceProfileInstance.auraDeviceId ?? 'no_device',
        'instance_id':
        auraDeviceProfileInstance.auraSessionId ?? 'no_instance',
        'platform': auraDeviceProfileInstance.auraPlatformName ?? 'no_type',
        'os_version': auraDeviceProfileInstance.auraOsVersion ?? 'no_os',
        'language': auraDeviceProfileInstance.auraLanguageCode ?? 'en',
        'timezone': auraDeviceProfileInstance.auraTimezoneName ?? 'UTC',
        'push_enabled': auraDeviceProfileInstance.auraPushEnabled,
        'useruid': auraAnalyticsSpyInstance.auraAppsFlyerUid,
        'safearea': auraDeviceProfileInstance.auraSafeAreaEnabled,
        'safearea_color':
        auraDeviceProfileInstance.auraSafeAreaColor ?? '',
        'useragent':
        auraDeviceProfileInstance.auraBaseUserAgent ?? 'unknown_useragent',
        'push':
        auraDeviceProfileInstance.auraLastPushData ?? <String, dynamic>{},
        'deep': deepLink,

        // при необходимости сюда тоже можно добавить savels,
        // но вы просили именно в auraToMap/app_data
      },
    };
  }
}

class AuraCourierService {
  final AuraBosunViewModel auraBosun;
  final InAppWebViewController? Function() auraGetWebViewController;

  AuraCourierService({
    required this.auraBosun,
    required this.auraGetWebViewController,
  });

  Future<InAppWebViewController?> _waitForController({
    Duration timeout = const Duration(seconds: 10),
    Duration interval = const Duration(milliseconds: 200),
  }) async {
    final AuraLoggerService logger = AuraLoggerService();
    final DateTime start = DateTime.now();

    while (DateTime.now().difference(start) < timeout) {
      final InAppWebViewController? c = auraGetWebViewController();
      if (c != null) {
        return c;
      }
      await Future<void>.delayed(interval);
    }

    logger.auraLogWarn('_waitForController: timeout, controller is still null');
    return null;
  }

  Future<void> auraPutDeviceToLocalStorage(String? token) async {
    final InAppWebViewController? auraController = await _waitForController();
    if (auraController == null) return;

    final Map<String, dynamic> auraMap = auraBosun.auraDeviceMap(token);
    AuraLoggerService().auraLogInfo("applocal (${jsonEncode(auraMap)});");

    try {
      await auraController.evaluateJavascript(
        source:
        "localStorage.setItem('app_data', JSON.stringify(${jsonEncode(auraMap)}));",
      );
    } catch (e, st) {
      AuraLoggerService()
          .auraLogError('auraPutDeviceToLocalStorage error: $e\n$st');
    }
  }

  Future<void> auraSendRawToPage(
      String? token, {
        String? deepLink,
      }) async {
    final InAppWebViewController? auraController = await _waitForController();
    if (auraController == null) return;

    final Map<String, dynamic> auraPayload =
    auraBosun.auraAppsFlyerPayload(token, deepLink: deepLink);

    final String auraJsonString = jsonEncode(auraPayload);

    AuraLoggerService().auraLogInfo('SendRawData: $auraJsonString');

    final String jsSafeJson = jsonEncode(auraJsonString);
    final String jsCode = 'sendRawData($jsSafeJson);';

    try {
      await auraController.evaluateJavascript(source: jsCode);
    } catch (e, st) {
      AuraLoggerService()
          .auraLogError('auraSendRawToPage evaluateJavascript error: $e\n$st');
    }
  }
}

// ============================================================================
// Статистика
// ============================================================================

Future<String> auraResolveFinalUrl(
    String startUrl, {
      int maxHops = 10,
    }) async {
  final HttpClient auraHttpClient = HttpClient();

  try {
    Uri auraCurrentUri = Uri.parse(startUrl);

    for (int auraIndex = 0; auraIndex < maxHops; auraIndex++) {
      final HttpClientRequest auraRequest =
      await auraHttpClient.getUrl(auraCurrentUri);
      auraRequest.followRedirects = false;
      final HttpClientResponse auraResponse = await auraRequest.close();

      if (auraResponse.isRedirect) {
        final String? auraLocationHeader =
        auraResponse.headers.value(HttpHeaders.locationHeader);
        if (auraLocationHeader == null || auraLocationHeader.isEmpty) {
          break;
        }

        final Uri auraNextUri = Uri.parse(auraLocationHeader);
        auraCurrentUri = auraNextUri.hasScheme
            ? auraNextUri
            : auraCurrentUri.resolveUri(auraNextUri);
        continue;
      }

      return auraCurrentUri.toString();
    }

    return auraCurrentUri.toString();
  } catch (error) {
    print('goldenLuxuryResolveFinalUrl error: $error');
    return startUrl;
  } finally {
    auraHttpClient.close(force: true);
  }
}

Future<void> auraPostStat({
  required String event,
  required int timeStart,
  required String url,
  required int timeFinish,
  required String appSid,
  int? firstPageLoadTs,
}) async {
  try {
    final String auraResolvedUrl = await auraResolveFinalUrl(url);

    final Map<String, dynamic> auraPayload = <String, dynamic>{
      'event': event,
      'timestart': timeStart,
      'timefinsh': timeFinish,
      'url': auraResolvedUrl,
      'appleID': '6762006586',
      'open_count': '$appSid/$timeStart',
    };

    print('goldenLuxuryStat $auraPayload');

    final http.Response auraResponse = await http.post(
      Uri.parse('$auraStatEndpoint/$appSid'),
      headers: <String, String>{
        'Content-Type': 'application/json',
      },
      body: jsonEncode(auraPayload),
    );

    print(
        'goldenLuxuryStat resp=${auraResponse.statusCode} body=${auraResponse.body}');
  } catch (error) {
    print('goldenLuxuryPostStat error: $error');
  }
}

// ============================================================================
// Банковские утилиты
// ============================================================================

bool auraIsBankScheme(Uri uri) {
  final String scheme = uri.scheme.toLowerCase();
  return kBankSchemes.contains(scheme);
}

bool auraIsBankDomain(Uri uri) {
  final String host = uri.host.toLowerCase();
  if (host.isEmpty) return false;

  for (final String bank in kBankDomains) {
    final String bankHost = bank.toLowerCase();
    if (host == bankHost || host.endsWith('.$bankHost')) {
      return true;
    }
  }
  return false;
}

Future<bool> auraOpenBank(Uri uri) async {
  try {
    if (auraIsBankScheme(uri)) {
      final bool ok = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      return ok;
    }

    if ((uri.scheme == 'http' || uri.scheme == 'https') &&
        auraIsBankDomain(uri)) {
      final bool ok = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      return ok;
    }
  } catch (e) {
    print('auraOpenBank error: $e; url=$uri');
  }
  return false;
}

// ============================================================================
// Главный WebView — Harbor
// ============================================================================

class AuraHarbor extends StatefulWidget {
  final String? auraSignal;

  const AuraHarbor({super.key, required this.auraSignal});

  @override
  State<AuraHarbor> createState() => _AuraHarborState();
}

class _AuraHarborState extends State<AuraHarbor>
    with WidgetsBindingObserver {
  InAppWebViewController? auraWebViewController;
  final String auraHomeUrl = 'https://data.paura.life/';

  int auraWebViewKeyCounter = 0;
  DateTime? auraSleepAt;
  bool auraVeilVisible = false;
  double auraWarmProgress = 0.0;
  late Timer auraWarmTimer;
  final int auraWarmSeconds = 6;
  bool auraCoverVisible = true;

  bool auraLoadedOnceSent = false;
  int? auraFirstPageTimestamp;

  AuraCourierService? auraCourier;
  AuraBosunViewModel? auraBosunInstance;

  String auraCurrentUrl = '';
  int auraStartLoadTimestamp = 0;

  final AuraDeviceProfile auraDeviceProfileInstance = AuraDeviceProfile();
  final AuraAnalyticsSpyService auraAnalyticsSpyInstance =
  AuraAnalyticsSpyService();

  final Set<String> auraSpecialSchemes = <String>{
    'tg',
    'telegram',
    'whatsapp',
    'viber',
    'skype',
    'fb-messenger',
    'sgnl',
    'tel',
    'mailto',
    'bnl',
  };

  final Set<String> auraExternalHosts = <String>{
    't.me',
    'telegram.me',
    'telegram.dog',
    'wa.me',
    'api.whatsapp.com',
    'chat.whatsapp.com',
    'm.me',
    'signal.me',
    'bnl.com',
    'www.bnl.com',
    'facebook.com',
    'www.facebook.com',
    'm.facebook.com',
    'instagram.com',
    'www.instagram.com',
    'twitter.com',
    'www.twitter.com',
    'x.com',
    'www.x.com',
  };

  String? auraDeepLinkFromPush;

  String? _baseUserAgent;
  String _currentUserAgent = "";
  String? _currentUrl;

  String? _serverUserAgent;

  bool _safeAreaEnabled = false;
  Color _safeAreaBackgroundColor = const Color(0xFF000000);

  bool _startupSendRawDone = false;

  String? _pendingLoadedJs;

  bool _loadedJsExecutedOnce = false;

  bool _isInGoogleAuth = false;

  // buttonswl/back
  List<String> _buttonWhitelist = <String>[];
  bool _showBackButton = false;

  static const MethodChannel _appsFlyerDeepLinkChannel =
  MethodChannel('appsflyer_deeplink_channel');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auraFirstPageTimestamp = DateTime.now().millisecondsSinceEpoch;
    _currentUrl = auraHomeUrl;

    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          auraCoverVisible = false;
        });
      }
    });

    // ЛОАДЕР СНИМАЕТСЯ ЧЕРЕЗ 8 СЕКУНД
    Future<void>.delayed(const Duration(seconds: 8), () {
      if (!mounted) return;
      setState(() {
        auraVeilVisible = true;
      });
    });

    _bindPushChannelFromAppDelegate();
    _bindAppsFlyerDeepLinkChannel();
    auraBootHarbor();
  }

  // ======================= AppsFlyer deep link bridge =======================

  void _bindAppsFlyerDeepLinkChannel() {
    _appsFlyerDeepLinkChannel.setMethodCallHandler(
          (MethodCall call) async {
        if (call.method == 'onDeepLink') {
          try {
            final dynamic args = call.arguments;

            Map<String, dynamic> payload;

            print(" Data Deepl link ${args.toString()}");
            if (args is Map) {
              payload = Map<String, dynamic>.from(args as Map);
            } else if (args is String) {
              payload = jsonDecode(args) as Map<String, dynamic>;
            } else {
              payload = <String, dynamic>{'raw': args.toString()};
            }

            AuraLoggerService().auraLogInfo(
              'AppsFlyer onDeepLink from iOS: $payload',
            );

            final dynamic raw = payload['raw'];
            if (raw is Map) {
              final Map<String, dynamic> normalized =
              Map<String, dynamic>.from(raw as Map);

              print("One Link Data $normalized");
              auraAnalyticsSpyInstance.auraSetOneLinkData(normalized);
            } else {
              auraAnalyticsSpyInstance.auraSetOneLinkData(payload);
            }
          } catch (e, st) {
            AuraLoggerService()
                .auraLogError('Error in onDeepLink handler: $e\n$st');
          }
        }
      },
    );
  }

  // ======================= Push Data bridge из AppDelegate ==================

  void _bindPushChannelFromAppDelegate() {
    const MethodChannel pushChannel = MethodChannel('com.example.fcm/push');

    pushChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'setPushData') {
        try {
          Map<String, dynamic> pushData;
          if (call.arguments is Map) {
            pushData = Map<String, dynamic>.from(call.arguments);
            print("Get Push Data $pushData");
          } else if (call.arguments is String) {
            pushData =
            jsonDecode(call.arguments as String) as Map<String, dynamic>;
          } else {
            pushData = <String, dynamic>{'raw': call.arguments.toString()};
          }

          AuraLoggerService()
              .auraLogInfo('Got push data from AppDelegate: $pushData');

          auraDeviceProfileInstance.auraLastPushData = pushData;

          final dynamic uriRaw = pushData['uri'] ?? pushData['deep_link'];
          if (uriRaw != null && uriRaw.toString().isNotEmpty) {
            final String u = uriRaw.toString();
            auraDeepLinkFromPush = u;
            await auraSaveCachedDeep(u);
          }
        } catch (e, st) {
          AuraLoggerService()
              .auraLogError('setPushData handler error: $e\n$st');
        }
      }
    });
  }

  // ---------------- User-Agent ----------------

  Future<void> _updateUserAgentFromServerPayload(
      Map<dynamic, dynamic> root) async {
    String? fullua;
    String? uatail;

    final dynamic content = root['content'];
    if (content is Map) {
      if (content['fullua'] != null &&
          content['fullua'].toString().trim().isNotEmpty) {
        fullua = content['fullua'].toString().trim();
      }
      if (content['uatail'] != null &&
          content['uatail'].toString().trim().isNotEmpty) {
        uatail = content['uatail'].toString().trim();
      }
    }

    if (fullua == null &&
        root['fullua'] != null &&
        root['fullua'].toString().trim().isNotEmpty) {
      fullua = root['fullua'].toString().trim();
    }
    if (uatail == null &&
        root['uatail'] != null &&
        root['uatail'].toString().trim().isNotEmpty) {
      uatail = root['uatail'].toString().trim();
    }

    if (uatail == null) {
      final dynamic adata = root['adata'];
      if (adata is Map &&
          adata['uatail'] != null &&
          adata['uatail'].toString().trim().isNotEmpty) {
        uatail = adata['uatail'].toString().trim();
      }
    }

    await _applyUserAgent(fullua: fullua, uatail: uatail);
  }

  Future<void> _applyUserAgent({String? fullua, String? uatail}) async {
    if (auraWebViewController == null) return;

    if (_baseUserAgent == null || _baseUserAgent!.trim().isEmpty) {
      try {
        final ua = await auraWebViewController!.evaluateJavascript(
          source: "navigator.userAgent",
        );
        if (ua is String && ua.trim().isNotEmpty) {
          _baseUserAgent = ua.trim();
          _currentUserAgent = _baseUserAgent!;
          auraDeviceProfileInstance.auraBaseUserAgent = _baseUserAgent;
          AuraLoggerService()
              .auraLogInfo('Base User-Agent detected: $_baseUserAgent');
        }
      } catch (e) {
        AuraLoggerService()
            .auraLogWarn('Failed to get base userAgent from JS: $e');
      }
    }

    if (_baseUserAgent == null || _baseUserAgent!.trim().isEmpty) {
      AuraLoggerService()
          .auraLogWarn('Base User-Agent is still null/empty, skip UA update');
      return;
    }

    AuraLoggerService().auraLogInfo(
        'Server UA payload: fullua="$fullua", uatail="$uatail", base="$_baseUserAgent"');

    String newUa;
    if (fullua != null && fullua.trim().isNotEmpty) {
      newUa = fullua.trim();
    } else if (uatail != null && uatail.trim().isNotEmpty) {
      newUa = "${_baseUserAgent!}/${uatail.trim()}";
    } else {
      newUa = "${_baseUserAgent!}";
    }

    _serverUserAgent = newUa;
    AuraLoggerService()
        .auraLogInfo('Server UA calculated and stored: $_serverUserAgent');
  }

  Future<void> _applyNormalUserAgentIfNeeded() async {
    if (auraWebViewController == null) return;

    if (_isInGoogleAuth) {
      AuraLoggerService().auraLogInfo(
          'Skip normal UA apply because we are in Google auth flow');
      return;
    }

    final String targetUa = _serverUserAgent ?? _baseUserAgent ?? 'random';

    if (targetUa == _currentUserAgent) {
      AuraLoggerService()
          .auraLogInfo('Normal UA unchanged, keeping: $_currentUserAgent');
      return;
    }

    AuraLoggerService()
        .auraLogInfo('Applying NORMAL WebView User-Agent: $targetUa');

    try {
      await auraWebViewController!.setSettings(
        settings: InAppWebViewSettings(userAgent: targetUa),
      );
      _currentUserAgent = targetUa;
      print('[UA] NORMAL WEBVIEW USER AGENT: $_currentUserAgent');
    } catch (e) {
      AuraLoggerService()
          .auraLogError('Error while setting normal User-Agent "$targetUa": $e');
    }
  }

  Future<void> printJsUserAgent() async {
    if (auraWebViewController == null) return;

    try {
      final ua = await auraWebViewController!.evaluateJavascript(
        source: "navigator.userAgent",
      );

      if (ua is String) {
        print('[JS UA] navigator.userAgent = $ua');
      } else {
        print('[JS UA] navigator.userAgent (non-string) = $ua');
      }
    } catch (e, st) {
      print('Error reading navigator.userAgent: $e\n$st');
    }
  }

  Future<void> debugPrintCurrentUserAgent() async {
    AuraLoggerService()
        .auraLogInfo('[STATE UA] _currentUserAgent = $_currentUserAgent');
    await printJsUserAgent();
  }

  // ---------- Логика для Google ----------

  bool _isGoogleUrl(Uri uri) {
    final String full = uri.toString().toLowerCase();
    return full.contains('google');
  }

  Future<void> _addRandomToUserAgentForGoogle() async {
    if (auraWebViewController == null) return;

    const String targetUa = 'random';

    if (_currentUserAgent == targetUa && _isInGoogleAuth) {
      AuraLoggerService().auraLogInfo(
          'Already in Google flow with random UA, skip reapply');
      return;
    }

    AuraLoggerService().auraLogInfo(
        'Switching User-Agent to RANDOM for Google URL: $targetUa');

    try {
      await auraWebViewController!.setSettings(
        settings: InAppWebViewSettings(userAgent: targetUa),
      );
      _currentUserAgent = targetUa;
      _isInGoogleAuth = true;
      print('[UA] GOOGLE RANDOM USER AGENT: $_currentUserAgent');
    } catch (e) {
      AuraLoggerService().auraLogError(
          'Error while setting RANDOM User-Agent for Google URL: $e');
    }
  }

  Future<void> _restoreUserAgentAfterGoogleIfNeeded() async {
    if (!_isInGoogleAuth) {
      return;
    }
    AuraLoggerService()
        .auraLogInfo('Restoring normal User-Agent after leaving Google URL');
    _isInGoogleAuth = false;
    await _applyNormalUserAgentIfNeeded();
  }

  Future<void> auraLoadLoadedFlag() async {
    final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
    auraLoadedOnceSent = auraPrefs.getBool(auraLoadedOnceKey) ?? false;
  }

  Future<void> auraSaveLoadedFlag() async {
    final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
    await auraPrefs.setBool(auraLoadedOnceKey, true);
    auraLoadedOnceSent = true;
  }

  Future<void> auraLoadCachedDeep() async {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      final String? auraCached = auraPrefs.getString(auraCachedDeepKey);
      if ((auraCached ?? '').isNotEmpty) {
        auraDeepLinkFromPush = auraCached;
      }
    } catch (_) {}
  }

  Future<void> auraSaveCachedDeep(String uri) async {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      await auraPrefs.setString(auraCachedDeepKey, uri);
    } catch (_) {}
  }

  Future<void> auraSendLoadedOnce({
    required String url,
    required int timestart,
  }) async {
    if (auraLoadedOnceSent) return;

    final int auraNow = DateTime.now().millisecondsSinceEpoch;

    await auraPostStat(
      event: 'Loaded',
      timeStart: timestart,
      timeFinish: auraNow,
      url: url,
      appSid: auraAnalyticsSpyInstance.auraAppsFlyerUid,
      firstPageLoadTs: auraFirstPageTimestamp,
    );

    await auraSaveLoadedFlag();
  }

  void auraBootHarbor() {
    auraStartWarmProgress();
    auraWireFcmHandlers();
    auraAnalyticsSpyInstance.auraStartTracking(
      onUpdate: () => setState(() {}),
    );
    auraBindNotificationTap();
    auraPrepareDeviceProfile();
  }

  // ====================== FCM ========================

  void auraWireFcmHandlers() {
    FirebaseMessaging.onMessage.listen((RemoteMessage auraMessage) async {
      final dynamic auraLink = auraMessage.data['uri'];
      if (auraLink != null) {
        final String auraUri = auraLink.toString();
        auraDeepLinkFromPush = auraUri;
        await auraSaveCachedDeep(auraUri);
      } else {
        auraResetHomeAfterDelay();
      }
    });

    FirebaseMessaging.onMessageOpenedApp
        .listen((RemoteMessage auraMessage) async {
      final dynamic auraLink = auraMessage.data['uri'];
      if (auraLink != null) {
        final String auraUri = auraLink.toString();
        auraDeepLinkFromPush = auraUri;
        await auraSaveCachedDeep(auraUri);

        auraNavigateToUri(auraUri);

        await auraPushDeviceInfo();
        await auraPushAppsFlyerData();
      } else {
        auraResetHomeAfterDelay();
      }
    });
  }

  // ====================== Tap по пушу с native ============================

  void auraBindNotificationTap() {
    MethodChannel('com.example.fcm/notification')
        .setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onNotificationTap') {
        final Map<String, dynamic> auraPayload =
        Map<String, dynamic>.from(call.arguments);
        final String? auraUriRaw = auraPayload['uri']?.toString();

        if (auraUriRaw != null &&
            auraUriRaw.isNotEmpty &&
            !auraUriRaw.contains('Нет URI')) {
          final String auraUri = auraUriRaw;
          auraDeepLinkFromPush = auraUri;
          await auraSaveCachedDeep(auraUri);

          if (!context.mounted) return;

          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute<Widget>(
              builder: (BuildContext context) => AuraTableView(auraUri),
            ),
                (Route<dynamic> route) => false,
          );

          await auraPushDeviceInfo();
          await auraPushAppsFlyerData();
        }
      }
    });
  }

  Future<void> auraPrepareDeviceProfile() async {
    try {
      await auraDeviceProfileInstance.auraInitialize();

      final FirebaseMessaging auraMessaging = FirebaseMessaging.instance;
      final NotificationSettings auraSettings =
      await auraMessaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      auraDeviceProfileInstance.auraPushEnabled =
          auraSettings.authorizationStatus == AuthorizationStatus.authorized ||
              auraSettings.authorizationStatus ==
                  AuthorizationStatus.provisional;

      await auraLoadLoadedFlag();
      await auraLoadCachedDeep();

      auraBosunInstance = AuraBosunViewModel(
        auraDeviceProfileInstance: auraDeviceProfileInstance,
        auraAnalyticsSpyInstance: auraAnalyticsSpyInstance,
      );

      auraCourier = AuraCourierService(
        auraBosun: auraBosunInstance!,
        auraGetWebViewController: () => auraWebViewController,
      );
    } catch (error) {
      AuraLoggerService().auraLogError('prepareDeviceProfile fail: $error');
    }
  }

  void auraNavigateToUri(String link) async {
    try {
      await auraWebViewController?.loadUrl(
        urlRequest: URLRequest(url: WebUri(link)),
      );
    } catch (error) {
      AuraLoggerService().auraLogError('navigate error: $error');
    }
  }

  void auraResetHomeAfterDelay() {
    Future<void>.delayed(const Duration(seconds: 3), () {
      try {
        auraWebViewController?.loadUrl(
          urlRequest: URLRequest(url: WebUri(auraHomeUrl)),
        );
      } catch (_) {}
    });
  }

  String? _resolveTokenForShip() {
    if (widget.auraSignal != null && widget.auraSignal!.isNotEmpty) {
      return widget.auraSignal;
    }
    return null;
  }

  Future<void> _sendAllDataToPageTwice() async {
    await auraPushDeviceInfo();
    // можно отправлять и AppsFlyer, если нужно
    // await auraPushAppsFlyerData();

    Future<void>.delayed(const Duration(seconds: 6), () async {
      await auraPushDeviceInfo();
      await auraPushAppsFlyerData();
    });
  }

  Future<void> auraPushDeviceInfo() async {
    final String? auraToken = _resolveTokenForShip();

    try {
      await auraCourier?.auraPutDeviceToLocalStorage(auraToken);
    } catch (error) {
      AuraLoggerService().auraLogError('pushDeviceInfo error: $error');
    }
  }

  Future<void> auraPushAppsFlyerData() async {
    final String? auraToken = _resolveTokenForShip();

    try {
      await auraCourier?.auraSendRawToPage(
        auraToken,
        deepLink: auraDeepLinkFromPush,
      );
    } catch (error) {
      AuraLoggerService().auraLogError('pushAppsFlyerData error: $error');
    }
  }

  void auraStartWarmProgress() {
    int auraTick = 0;
    auraWarmProgress = 0.0;

    auraWarmTimer =
        Timer.periodic(const Duration(milliseconds: 100), (Timer timer) {
          if (!mounted) return;

          setState(() {
            auraTick++;
            auraWarmProgress = auraTick / (auraWarmSeconds * 10);

            if (auraWarmProgress >= 1.0) {
              auraWarmProgress = 1.0;
              auraWarmTimer.cancel();
            }
          });
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      auraSleepAt = DateTime.now();
    }

    if (state == AppLifecycleState.resumed) {
      if (Platform.isIOS && auraSleepAt != null) {
        final DateTime auraNow = DateTime.now();
        final Duration auraDrift = auraNow.difference(auraSleepAt!);

        if (auraDrift > const Duration(minutes: 25)) {
          auraReboardHarbor();
        }
      }
      auraSleepAt = null;
    }
  }

  void auraReboardHarbor() {
    if (!mounted) return;

    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute<Widget>(
          builder: (BuildContext context) =>
              AuraHarbor(auraSignal: widget.auraSignal),
        ),
            (Route<dynamic> route) => false,
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    auraWarmTimer.cancel();
    super.dispose();
  }

  // ===================== Email / mailto =====================

  bool auraIsBareEmail(Uri uri) {
    final String auraScheme = uri.scheme;
    if (auraScheme.isNotEmpty) return false;
    final String auraRaw = uri.toString();
    return auraRaw.contains('@') && !auraRaw.contains(' ');
  }

  Uri auraToMailto(Uri uri) {
    final String auraFull = uri.toString();
    final List<String> auraParts = auraFull.split('?');
    final String auraEmail = auraParts.first;
    final Map<String, String> auraQueryParams = auraParts.length > 1
        ? Uri.splitQueryString(auraParts[1])
        : <String, String>{};

    return Uri(
      scheme: 'mailto',
      path: auraEmail,
      queryParameters:
      auraQueryParams.isEmpty ? null : auraQueryParams,
    );
  }

  /// Открытие mailto: + fallback в Gmail Web, если нет клиента
  Future<bool> auraOpenMailExternal(Uri mailto) async {
    try {
      final String scheme = mailto.scheme.toLowerCase();
      final String path = mailto.path.toLowerCase();

      AuraLoggerService().auraLogInfo(
          'auraOpenMailExternal: scheme=$scheme path=$path uri=$mailto');

      if (scheme != 'mailto') {
        final bool ok = await launchUrl(
          mailto,
          mode: LaunchMode.externalApplication,
        );
        AuraLoggerService()
            .auraLogInfo('auraOpenMailExternal: non-mailto result=$ok');
        return ok;
      }

      final bool can = await canLaunchUrl(mailto);
      AuraLoggerService()
          .auraLogInfo('auraOpenMailExternal: canLaunchUrl(mailto) = $can');

      if (can) {
        final bool ok = await launchUrl(
          mailto,
          mode: LaunchMode.externalApplication,
        );
        AuraLoggerService().auraLogInfo(
            'auraOpenMailExternal: externalApplication result=$ok');
        if (ok) return true;
      }

      AuraLoggerService().auraLogWarn(
          'auraOpenMailExternal: no native handler for mailto, fallback to Gmail Web');
      final Uri gmailUri = auraGmailizeMailto(mailto);
      final bool webOk = await auraOpenWeb(gmailUri);
      AuraLoggerService().auraLogInfo(
          'auraOpenMailExternal: Gmail Web fallback result=$webOk');
      return webOk;
    } catch (e, st) {
      AuraLoggerService()
          .auraLogError('auraOpenMailExternal error: $e\n$st; url=$mailto');
      return false;
    }
  }

  Future<bool> auraOpenMailWeb(Uri mailto) async {
    final Uri auraGmailUri = auraGmailizeMailto(mailto);
    return auraOpenWeb(auraGmailUri);
  }

  Uri auraGmailizeMailto(Uri mailUri) {
    final Map<String, String> auraQueryParams = mailUri.queryParameters;

    final Map<String, String> auraParams = <String, String>{
      'view': 'cm',
      'fs': '1',
      if (mailUri.path.isNotEmpty) 'to': mailUri.path,
      if ((auraQueryParams['subject'] ?? '').isNotEmpty)
        'su': auraQueryParams['subject']!,
      if ((auraQueryParams['body'] ?? '').isNotEmpty)
        'body': auraQueryParams['body']!,
      if ((auraQueryParams['cc'] ?? '').isNotEmpty)
        'cc': auraQueryParams['cc']!,
      if ((auraQueryParams['bcc'] ?? '').isNotEmpty)
        'bcc': auraQueryParams['bcc']!,
    };

    return Uri.https('mail.google.com', '/mail/', auraParams);
  }

  // =========================================================

  bool auraIsPlatformLink(Uri uri) {
    final String auraScheme = uri.scheme.toLowerCase();
    if (auraSpecialSchemes.contains(auraScheme)) {
      return true;
    }

    if (auraScheme == 'http' || auraScheme == 'https') {
      final String auraHost = uri.host.toLowerCase();

      if (auraExternalHosts.contains(auraHost)) {
        return true;
      }

      if (auraHost.endsWith('t.me')) return true;
      if (auraHost.endsWith('wa.me')) return true;
      if (auraHost.endsWith('m.me')) return true;
      if (auraHost.endsWith('signal.me')) return true;
      if (auraHost.endsWith('facebook.com')) return true;
      if (auraHost.endsWith('instagram.com')) return true;
      if (auraHost.endsWith('twitter.com')) return true;
      if (auraHost.endsWith('x.com')) return true;
    }

    return false;
  }

  String auraDigitsOnly(String source) =>
      source.replaceAll(RegExp(r'[^0-9+]'), '');

  Uri auraHttpizePlatformUri(Uri uri) {
    final String auraScheme = uri.scheme.toLowerCase();

    if (auraScheme == 'tg' || auraScheme == 'telegram') {
      final Map<String, String> auraQp = uri.queryParameters;
      final String? auraDomain = auraQp['domain'];

      if (auraDomain != null && auraDomain.isNotEmpty) {
        return Uri.https(
          't.me',
          '/$auraDomain',
          <String, String>{
            if (auraQp['start'] != null) 'start': auraQp['start']!,
          },
        );
      }

      final String auraPath = uri.path.isNotEmpty ? uri.path : '';

      return Uri.https(
        't.me',
        '/$auraPath',
        uri.queryParameters.isEmpty ? null : uri.queryParameters,
      );
    }

    if ((auraScheme == 'http' || auraScheme == 'https') &&
        uri.host.toLowerCase().endsWith('t.me')) {
      return uri;
    }

    if (auraScheme == 'viber') {
      return uri;
    }

    if (auraScheme == 'whatsapp') {
      final Map<String, String> auraQp = uri.queryParameters;
      final String? auraPhone = auraQp['phone'];
      final String? auraText = auraQp['text'];

      if (auraPhone != null && auraPhone.isNotEmpty) {
        return Uri.https(
          'wa.me',
          '/${auraDigitsOnly(auraPhone)}',
          <String, String>{
            if (auraText != null && auraText.isNotEmpty) 'text': auraText,
          },
        );
      }

      return Uri.https(
        'wa.me',
        '/',
        <String, String>{
          if (auraText != null && auraText.isNotEmpty) 'text': auraText,
        },
      );
    }

    if ((auraScheme == 'http' || auraScheme == 'https') &&
        (uri.host.toLowerCase().endsWith('wa.me') ||
            uri.host.toLowerCase().endsWith('whatsapp.com'))) {
      return uri;
    }

    if (auraScheme == 'skype') {
      return uri;
    }

    if (auraScheme == 'fb-messenger') {
      final String auraPath =
      uri.pathSegments.isNotEmpty ? uri.pathSegments.join('/') : '';
      final Map<String, String> auraQp = uri.queryParameters;

      final String auraId = auraQp['id'] ?? auraQp['user'] ?? auraPath;

      if (auraId.isNotEmpty) {
        return Uri.https(
          'm.me',
          '/$auraId',
          uri.queryParameters.isEmpty ? null : uri.queryParameters,
        );
      }

      return Uri.https(
        'm.me',
        '/',
        uri.queryParameters.isEmpty ? null : uri.queryParameters,
      );
    }

    if (auraScheme == 'sgnl') {
      final Map<String, String> auraQp = uri.queryParameters;
      final String? auraPhone = auraQp['phone'];
      final String? auraUsername = auraQp['username'];

      if (auraPhone != null && auraPhone.isNotEmpty) {
        return Uri.https(
          'signal.me',
          '/#p/${auraDigitsOnly(auraPhone)}',
        );
      }

      if (auraUsername != null && auraUsername.isNotEmpty) {
        return Uri.https(
          'signal.me',
          '/#u/$auraUsername',
        );
      }

      final String auraPath = uri.pathSegments.join('/');
      if (auraPath.isNotEmpty) {
        return Uri.https(
          'signal.me',
          '/$auraPath',
          uri.queryParameters.isEmpty ? null : uri.queryParameters,
        );
      }

      return uri;
    }

    if (auraScheme == 'tel') {
      return Uri.parse('tel:${auraDigitsOnly(uri.path)}');
    }

    if (auraScheme == 'mailto') {
      return uri;
    }

    if (auraScheme == 'bnl') {
      final String auraNewPath = uri.path.isNotEmpty ? uri.path : '';
      return Uri.https(
        'bnl.com',
        '/$auraNewPath',
        uri.queryParameters.isEmpty ? null : uri.queryParameters,
      );
    }

    return uri;
  }

  Future<bool> auraOpenWeb(Uri uri) async {
    try {
      if (await launchUrl(
        uri,
        mode: LaunchMode.inAppBrowserView,
      )) {
        return true;
      }

      return await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
    } catch (error) {
      try {
        return await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        return false;
      }
    }
  }

  Future<bool> auraOpenExternal(Uri uri) async {
    try {
      return await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
    } catch (error) {
      return false;
    }
  }

  void auraHandleServerSavedata(String savedata) {
    print('onServerResponse savedata: $savedata');

    if(savedata=='false'){
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute<Widget>(
          builder: (BuildContext context) =>   AuraHelpLite(),
        ),
            (Route<dynamic> route) => false,
      );


    }
  }

  Color _parseHexColor(String hex) {
    String value = hex.trim();
    if (value.startsWith('#')) value = value.substring(1);
    if (value.length == 6) {
      value = 'FF$value';
    }
    final intColor = int.tryParse(value, radix: 16) ?? 0xFF000000;
    return Color(intColor);
  }

  /// Обновить localStorage('app_data') по актуальному auraDeviceProfileInstance
  Future<void> _updateAppDataInLocalStorageFromProfile() async {
    if (auraWebViewController == null) return;

    final String? token = _resolveTokenForShip();
    final Map<String, dynamic> map =
    auraDeviceProfileInstance.auraToMap(fcmToken: token);

    AuraLoggerService()
        .auraLogInfo('updateAppDataFromProfile: ${jsonEncode(map)}');

    try {
      await auraWebViewController!.evaluateJavascript(
        source:
        "localStorage.setItem('app_data', JSON.stringify(${jsonEncode(map)}));",
      );
    } catch (e, st) {
      AuraLoggerService().auraLogError(
          'updateAppDataInLocalStorageFromProfile error: $e\n$st');
    }
  }

  // НОВОЕ: парсинг buttonswl и savels
  void _updateExtraDataFromServerPayload(Map<dynamic, dynamic> root) {
    try {
      final dynamic adataRaw = root['adata'];
      if (adataRaw is Map) {
        final Map adata = adataRaw;

        // buttonswl
        final dynamic buttonswlRaw = adata['buttonswl'];
        if (buttonswlRaw is List) {
          final List<String> list = buttonswlRaw
              .where((e) => e != null)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
          setState(() {
            _buttonWhitelist = list;
          });
          AuraLoggerService()
              .auraLogInfo('buttonswl updated: $_buttonWhitelist');
          _updateBackButtonVisibility();
        }

        // savels -> сохраняем в профиль и перезаписываем app_data через auraToMap
        final dynamic savelsRaw = adata['savels'];
        if (savelsRaw is Map) {
          auraDeviceProfileInstance.auraSavels =
          Map<String, dynamic>.from(savelsRaw);
          AuraLoggerService().auraLogInfo(
              'savels stored in profile: ${auraDeviceProfileInstance.auraSavels}');
          _updateAppDataInLocalStorageFromProfile();
        }
      }
    } catch (e, st) {
      AuraLoggerService()
          .auraLogError('Error in _updateExtraDataFromServerPayload: $e\n$st');
    }
  }

  void _updateSafeAreaFromServerPayload(Map<dynamic, dynamic> root) {
    AuraLoggerService()
        .auraLogInfo('SAFEAREA RAW PAYLOAD: ${jsonEncode(root)}');

    bool? safearea;
    String? bgLightHex;
    String? bgDarkHex;

    final dynamic content = root['content'];
    if (content is Map) {
      if (content['safearea'] != null) {
        final dynamic raw = content['safearea'];
        if (raw is bool) {
          safearea = raw;
        } else if (raw is String) {
          final String v = raw.toLowerCase().trim();
          if (v == 'true' || v == '1' || v == 'yes') safearea = true;
          if (v == 'false' || v == '0' || v == 'no') safearea = false;
        } else if (raw is num) {
          safearea = raw != 0;
        }
      }

      if (content['safearea_color'] != null &&
          content['safearea_color'].toString().trim().isNotEmpty) {
        bgLightHex = content['safearea_color'].toString().trim();
        bgDarkHex = bgLightHex;
      }
    }

    final dynamic adata = root['adata'];
    if (adata is Map) {
      if (safearea == null && adata['safearea'] != null) {
        final dynamic raw = adata['safearea'];
        if (raw is bool) {
          safearea = raw;
        } else if (raw is String) {
          final String v = raw.toLowerCase().trim();
          if (v == 'true' || v == '1' || v == 'yes') safearea = true;
          if (v == 'false' || v == '0' || v == 'no') safearea = false;
        } else if (raw is num) {
          safearea = raw != 0;
        }
      }

      if (adata['bgsareaw'] != null &&
          adata['bgsareaw'].toString().trim().isNotEmpty) {
        bgLightHex = adata['bgsareaw'].toString().trim();
      }
      if (adata['bgsareab'] != null &&
          adata['bgsareab'].toString().trim().isNotEmpty) {
        bgDarkHex = adata['bgsareab'].toString().trim();
      }
    }

    if (safearea == null && root['safearea'] != null) {
      final dynamic raw = root['safearea'];
      if (raw is bool) {
        safearea = raw;
      } else if (raw is String) {
        final String v = raw.toLowerCase().trim();
        if (v == 'true' || v == '1' || v == 'yes') safearea = true;
        if (v == 'false' || v == '0' || v == 'no') safearea = false;
      } else if (raw is num) {
        safearea = raw != 0;
      }
    }

    AuraLoggerService().auraLogInfo(
        'SAFEAREA PARSED: enabled=$safearea, light=$bgLightHex, dark=$bgDarkHex');

    if (safearea == null) {
      return;
    }

    final Brightness platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;

    String? chosenHex;
    if (platformBrightness == Brightness.light) {
      chosenHex = bgLightHex ?? bgDarkHex;
    } else {
      chosenHex = bgDarkHex ?? bgLightHex;
    }

    final bool enabled = safearea;
    Color background =
    enabled ? const Color(0xFF1A1A22) : const Color(0xFF000000);

    if (enabled && chosenHex != null && chosenHex.isNotEmpty) {
      background = _parseHexColor(chosenHex);
    }

    setState(() {
      _safeAreaEnabled = enabled;
      _safeAreaBackgroundColor = background;
      auraDeviceProfileInstance.auraSafeAreaEnabled = enabled;
      auraDeviceProfileInstance.auraSafeAreaColor =
      enabled ? (chosenHex ?? '#1A1A22') : '';
    });

    AuraLoggerService().auraLogInfo(
        'SAFEAREA STATE UPDATED: enabled=$_safeAreaEnabled, color=$_safeAreaBackgroundColor (brightness=$platformBrightness)');
  }

  // логика показа/скрытия кнопки назад

  bool _matchesButtonWhitelist(String url) {
    if (url.isEmpty) return false;
    Uri? uri;
    try {
      uri = Uri.parse(url);
    } catch (_) {
      return false;
    }

    final String host = uri.host.toLowerCase();
    final String full = uri.toString();

    for (final String item in _buttonWhitelist) {
      final String trimmed = item.trim();
      if (trimmed.isEmpty) continue;

      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        if (full.startsWith(trimmed)) return true;
      } else {
        final String domain = trimmed.toLowerCase();
        if (host == domain || host.endsWith('.$domain')) return true;
      }
    }

    return false;
  }

  Future<void> _updateBackButtonVisibility() async {
    final String current = _currentUrl ?? auraCurrentUrl;
    final bool shouldShow = _matchesButtonWhitelist(current);
    if (shouldShow != _showBackButton) {
      setState(() {
        _showBackButton = shouldShow;
      });
    }
  }

  Future<void> _handleBackButtonPressed() async {
    if (auraWebViewController == null) return;
    try {
      if (await auraWebViewController!.canGoBack()) {
        await auraWebViewController!.goBack();
      } else {
        await auraWebViewController!.loadUrl(
          urlRequest: URLRequest(url: WebUri(auraHomeUrl)),
        );
      }
    } catch (e, st) {
      AuraLoggerService()
          .auraLogError('Error on back button pressed: $e\n$st');
    }
  }

  @override
  Widget build(BuildContext context) {
    auraBindNotificationTap();

    final Color bgColor =
    _safeAreaEnabled ? _safeAreaBackgroundColor : Colors.black;

    final Widget webView = Stack(
      children: <Widget>[
        if (auraCoverVisible)
          const Center(child: AuraLoader())
        else
          Container(
            color: bgColor,
            child: Stack(
              children: <Widget>[
                InAppWebView(
                  key: ValueKey<int>(auraWebViewKeyCounter),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true,
                    disableDefaultErrorPage: true,
                    mediaPlaybackRequiresUserGesture: false,
                    allowsInlineMediaPlayback: true,
                    allowsPictureInPictureMediaPlayback: true,
                    useOnDownloadStart: true,
                    javaScriptCanOpenWindowsAutomatically: true,
                    useShouldOverrideUrlLoading: true,
                    supportMultipleWindows: true,
                    transparentBackground: true,
                  ),
                  initialUrlRequest: URLRequest(
                    url: WebUri(auraHomeUrl),
                  ),
                  onWebViewCreated:
                      (InAppWebViewController controller) async {
                    auraWebViewController = controller;
                    _currentUrl = auraHomeUrl;

                    auraBosunInstance ??= AuraBosunViewModel(
                      auraDeviceProfileInstance: auraDeviceProfileInstance,
                      auraAnalyticsSpyInstance: auraAnalyticsSpyInstance,
                    );

                    auraCourier ??= AuraCourierService(
                      auraBosun: auraBosunInstance!,
                      auraGetWebViewController: () => auraWebViewController,
                    );

                    try {
                      final ua = await controller.evaluateJavascript(
                        source: "navigator.userAgent",
                      );
                      if (ua is String && ua.trim().isNotEmpty) {
                        _baseUserAgent = ua.trim();
                        _currentUserAgent = _baseUserAgent!;
                        auraDeviceProfileInstance.auraBaseUserAgent =
                            _baseUserAgent;
                        AuraLoggerService().auraLogInfo(
                            'Initial WebView User-Agent: $_baseUserAgent');
                        print(
                            '[UA] INITIAL WEBVIEW USER AGENT: $_baseUserAgent');
                      }
                    } catch (e) {
                      AuraLoggerService().auraLogWarn(
                          'Failed to read navigator.userAgent on create: $e');
                    }

                    await _applyNormalUserAgentIfNeeded();

                    controller.addJavaScriptHandler(
                      handlerName: 'onServerResponse',
                      callback: (List<dynamic> args) async {
                        if (args.isEmpty) return null;

                        print("Get Data server $args");

                        try {
                          dynamic first = args[0];

                          if (first is List && first.isNotEmpty) {
                            first = first.first;
                          }

                          if (first is Map) {
                            final Map<dynamic, dynamic> root = first;

                            if (root['savedata'] != null) {
                              auraHandleServerSavedata(
                                  root['savedata'].toString());
                            }

                            _updateExtraDataFromServerPayload(root);
                            _updateSafeAreaFromServerPayload(root);
                            await _updateUserAgentFromServerPayload(root);

                            await _applyNormalUserAgentIfNeeded();

                            try {
                              if (!_loadedJsExecutedOnce) {
                                final dynamic adataRaw = root['adata'];
                                if (adataRaw is Map) {
                                  final Map adata = adataRaw;
                                  final dynamic loadedJsRaw =
                                  adata['loadedjs'];
                                  if (loadedJsRaw != null) {
                                    final String loadedJs =
                                    loadedJsRaw.toString().trim();
                                    if (loadedJs.isNotEmpty) {
                                      _pendingLoadedJs = loadedJs;
                                      AuraLoggerService().auraLogInfo(
                                        'loadedjs received, will execute ONCE after 6 seconds',
                                      );

                                      Future<void>.delayed(
                                        const Duration(seconds: 6),
                                            () async {
                                          if (!mounted) return;
                                          if (_loadedJsExecutedOnce) {
                                            AuraLoggerService().auraLogInfo(
                                                'Skipping loadedjs: already executed once');
                                            return;
                                          }
                                          if (auraWebViewController == null) {
                                            AuraLoggerService().auraLogWarn(
                                                'Skipping loadedjs execution: controller is null');
                                            return;
                                          }
                                          final String? jsToRun =
                                              _pendingLoadedJs;
                                          if (jsToRun == null ||
                                              jsToRun.isEmpty) {
                                            return;
                                          }
                                          AuraLoggerService().auraLogInfo(
                                              'Executing loadedjs from server payload (ONCE, delayed 6s)');
                                          try {
                                            await auraWebViewController
                                                ?.evaluateJavascript(
                                              source: jsToRun,
                                            );
                                            _loadedJsExecutedOnce = true;
                                          } catch (e, st) {
                                            AuraLoggerService().auraLogError(
                                                'Error executing delayed loadedjs: $e\n$st');
                                          }
                                        },
                                      );
                                    }
                                  }
                                }
                              } else {
                                AuraLoggerService().auraLogInfo(
                                    'loadedjs ignored: already executed once earlier');
                              }
                            } catch (e, st) {
                              AuraLoggerService().auraLogError(
                                  'Error scheduling loadedjs: $e\n$st');
                            }
                          }
                        } catch (e, st) {
                          print('onServerResponse error: $e\n$st');
                        }

                        return null;
                      },
                    );
                  },
                  onPermissionRequest: (controller, request) async {
                    // Очень важно: дать разрешение на video/audio, когда его запрашивает страница
                    return PermissionResponse(
                      resources: request.resources,
                      action: PermissionResponseAction.GRANT,
                    );
                  },
                  onLoadStart:
                      (InAppWebViewController controller, Uri? uri) async {
                    setState(() {
                      auraStartLoadTimestamp =
                          DateTime.now().millisecondsSinceEpoch;
                    });

                    final Uri? auraViewUri = uri;
                    if (auraViewUri != null) {
                      _currentUrl = auraViewUri.toString();

                      if (_isGoogleUrl(auraViewUri)) {
                        await _addRandomToUserAgentForGoogle();
                      } else {
                        await _restoreUserAgentAfterGoogleIfNeeded();
                        await _applyNormalUserAgentIfNeeded();
                      }

                      await _updateBackButtonVisibility();

                      if (auraIsBareEmail(auraViewUri)) {
                        try {
                          await controller.stopLoading();
                        } catch (_) {}
                        final Uri auraMailto = auraToMailto(auraViewUri);
                        await auraOpenMailExternal(auraMailto);
                        return;
                      }

                      final String auraScheme =
                      auraViewUri.scheme.toLowerCase();

                      if (auraScheme == 'mailto') {
                        try {
                          await controller.stopLoading();
                        } catch (_) {}
                        await auraOpenMailExternal(auraViewUri);
                        return;
                      }

                      if (auraIsBankScheme(auraViewUri)) {
                        try {
                          await controller.stopLoading();
                        } catch (_) {}
                        await auraOpenBank(auraViewUri);
                        return;
                      }

                      if (auraScheme != 'http' && auraScheme != 'https') {
                        try {
                          await controller.stopLoading();
                        } catch (_) {}
                      }
                    }
                  },
                  onLoadError: (
                      InAppWebViewController controller,
                      Uri? uri,
                      int code,
                      String message,
                      ) async {
                    final int auraNow =
                        DateTime.now().millisecondsSinceEpoch;
                    final String auraEvent =
                        'InAppWebViewError(code=$code, message=$message)';

                    await auraPostStat(
                      event: auraEvent,
                      timeStart: auraNow,
                      timeFinish: auraNow,
                      url: uri?.toString() ?? '',
                      appSid: auraAnalyticsSpyInstance.auraAppsFlyerUid,
                      firstPageLoadTs: auraFirstPageTimestamp,
                    );
                  },
                  onReceivedError: (
                      InAppWebViewController controller,
                      WebResourceRequest request,
                      WebResourceError error,
                      ) async {
                    final int auraNow =
                        DateTime.now().millisecondsSinceEpoch;
                    final String auraDescription =
                    (error.description ?? '').toString();
                    final String auraEvent =
                        'WebResourceError(code=$error, message=$auraDescription)';

                    await auraPostStat(
                      event: auraEvent,
                      timeStart: auraNow,
                      timeFinish: auraNow,
                      url: request.url?.toString() ?? '',
                      appSid: auraAnalyticsSpyInstance.auraAppsFlyerUid,
                      firstPageLoadTs: auraFirstPageTimestamp,
                    );
                  },
                  onLoadStop:
                      (InAppWebViewController controller, Uri? uri) async {
                    setState(() {
                      auraCurrentUrl = uri.toString();
                      _currentUrl = auraCurrentUrl;
                    });

                    if (uri != null && !_isGoogleUrl(uri)) {
                      await _restoreUserAgentAfterGoogleIfNeeded();
                      await _applyNormalUserAgentIfNeeded();
                    }

                    await debugPrintCurrentUserAgent();

                    await _sendAllDataToPageTwice();
                    await _updateBackButtonVisibility();

                    Future<void>.delayed(
                      const Duration(seconds: 20),
                          () {
                        auraSendLoadedOnce(
                          url: auraCurrentUrl.toString(),
                          timestart: auraStartLoadTimestamp,
                        );
                      },
                    );
                  },
                  shouldOverrideUrlLoading:
                      (InAppWebViewController controller,
                      NavigationAction action) async {
                    final Uri? auraUri = action.request.url;
                    if (auraUri == null) {
                      return NavigationActionPolicy.ALLOW;
                    }

                    _currentUrl = auraUri.toString();
                    await _updateBackButtonVisibility();

                    if (_isGoogleUrl(auraUri)) {
                      await _addRandomToUserAgentForGoogle();
                    } else {
                      await _restoreUserAgentAfterGoogleIfNeeded();
                      await _applyNormalUserAgentIfNeeded();
                    }

                    if (auraIsBareEmail(auraUri)) {
                      final Uri auraMailto = auraToMailto(auraUri);
                      await auraOpenMailExternal(auraMailto);
                      return NavigationActionPolicy.CANCEL;
                    }

                    final String auraScheme = auraUri.scheme.toLowerCase();

                    if (auraScheme == 'mailto') {
                      await auraOpenMailExternal(auraUri);
                      return NavigationActionPolicy.CANCEL;
                    }

                    if (auraIsBankScheme(auraUri)) {
                      await auraOpenBank(auraUri);
                      return NavigationActionPolicy.CANCEL;
                    }

                    if ((auraScheme == 'http' || auraScheme == 'https') &&
                        auraIsBankDomain(auraUri)) {
                      await auraOpenBank(auraUri);

                      if (_isAdobeRedirect(auraUri)) {
                        if (context.mounted) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  AdobeRedirectScreen(uri: auraUri),
                            ),
                          );
                        }
                        return NavigationActionPolicy.CANCEL;
                      }
                      return NavigationActionPolicy.CANCEL;
                    }

                    if (auraScheme == 'tel') {
                      await launchUrl(
                        auraUri,
                        mode: LaunchMode.externalApplication,
                      );
                      return NavigationActionPolicy.CANCEL;
                    }

                    final String host = auraUri.host.toLowerCase();
                    final bool auraIsSocial =
                        host.endsWith('facebook.com') ||
                            host.endsWith('instagram.com') ||
                            host.endsWith('twitter.com') ||
                            host.endsWith('x.com');

                    if (auraIsSocial) {
                      await auraOpenExternal(auraUri);
                      return NavigationActionPolicy.CANCEL;
                    }

                    if (auraIsPlatformLink(auraUri)) {
                      final Uri auraWebUri =
                      auraHttpizePlatformUri(auraUri);
                      await auraOpenExternal(auraWebUri);
                      return NavigationActionPolicy.CANCEL;
                    }

                    if (auraScheme != 'http' && auraScheme != 'https') {
                      return NavigationActionPolicy.CANCEL;
                    }

                    return NavigationActionPolicy.ALLOW;
                  },
                  onCreateWindow:
                      (InAppWebViewController controller,
                      CreateWindowAction request) async {
                    final Uri? auraUri = request.request.url;
                    if (auraUri == null) {
                      return false;
                    }

                    _currentUrl = auraUri.toString();
                    await _updateBackButtonVisibility();

                    if (_isGoogleUrl(auraUri)) {
                      await _addRandomToUserAgentForGoogle();
                    } else {
                      await _restoreUserAgentAfterGoogleIfNeeded();
                      await _applyNormalUserAgentIfNeeded();
                    }

                    if (auraIsBankScheme(auraUri) ||
                        ((auraUri.scheme == 'http' ||
                            auraUri.scheme == 'https') &&
                            auraIsBankDomain(auraUri))) {
                      await auraOpenBank(auraUri);
                      return false;
                    }

                    if (auraIsBareEmail(auraUri)) {
                      final Uri auraMailto = auraToMailto(auraUri);
                      await auraOpenMailExternal(auraMailto);
                      return false;
                    }

                    final String auraScheme = auraUri.scheme.toLowerCase();

                    if (auraScheme == 'mailto') {
                      await auraOpenMailExternal(auraUri);
                      return false;
                    }

                    if (auraScheme == 'tel') {
                      await launchUrl(
                        auraUri,
                        mode: LaunchMode.externalApplication,
                      );
                      return false;
                    }

                    final String host = auraUri.host.toLowerCase();
                    final bool auraIsSocial =
                        host.endsWith('facebook.com') ||
                            host.endsWith('instagram.com') ||
                            host.endsWith('twitter.com') ||
                            host.endsWith('x.com');

                    if (auraIsSocial) {
                      await auraOpenExternal(auraUri);
                      return false;
                    }

                    if (auraIsPlatformLink(auraUri)) {
                      final Uri auraWebUri =
                      auraHttpizePlatformUri(auraUri);
                      await auraOpenExternal(auraWebUri);
                      return false;
                    }

                    if (auraScheme == 'http' || auraScheme == 'https') {
                      controller.loadUrl(
                        urlRequest: URLRequest(
                          url: WebUri(auraUri.toString()),
                        ),
                      );
                    }

                    return false;
                  },
                  onDownloadStartRequest:
                      (InAppWebViewController controller,
                      DownloadStartRequest req) async {
                    await auraOpenExternal(req.url);
                  },
                ),
                Visibility(
                  visible: !auraVeilVisible,
                  child: const Center(child: AuraLoader()),
                ),
              ],
            ),
          ),
      ],
    );

    // Верхняя панель с кнопкой "Назад" под SafeArea
    final Widget topBackBar = (_safeAreaEnabled && _showBackButton)
        ? Container(
      color: _safeAreaBackgroundColor,
      padding: const EdgeInsets.only(left: 4, right: 4),
      height: 48,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: _handleBackButtonPressed,
          ),
        ],
      ),
    )
        : const SizedBox.shrink();

    final Widget fullScreen = Column(
      children: [
        topBackBar,
        Expanded(child: webView),
      ],
    );

    final Widget body = _safeAreaEnabled
        ? SafeArea(
      child: fullScreen,
    )
        : fullScreen;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: bgColor,
        body: SizedBox.expand(
          child: ColoredBox(
            color: bgColor,
            child: body,
          ),
        ),
      ),
    );
  }

  bool _isAdobeRedirect(Uri uri) {
    final String host = uri.host.toLowerCase();
    return host == 'c00.adobe.com';
  }
}

// ---------------------- Экран для c00.adobe.com ----------------------

class AdobeRedirectScreen extends StatelessWidget {
  final Uri uri;

  const AdobeRedirectScreen({super.key, required this.uri});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF111111),
      body: Padding(
        padding: EdgeInsets.all(20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "Go to the App Store and download the app.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                ),
              ),
              SizedBox(height: 24),
              SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// main()
// ============================================================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp();
  FirebaseMessaging.onBackgroundMessage(auraFcmBackgroundHandler);

  if (Platform.isAndroid) {
    await InAppWebViewController.setWebContentsDebuggingEnabled(true);
  }

  tz_data.initializeTimeZones();

  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: AuraHall(),
    ),
  );
}