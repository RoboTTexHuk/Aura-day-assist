import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as AuraMath;
import 'dart:ui';

import 'package:appsflyer_sdk/appsflyer_sdk.dart'
    show AppsFlyerOptions, AppsflyerSdk;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, SystemUiOverlayStyle;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as AuraTimezoneData;
import 'package:timezone/timezone.dart' as AuraTimezone;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

// Если эти классы есть в main.dart – оставь импорт.
import 'main.dart' show MafiaHarbor, CaptainHarbor, BillHarbor;

// ============================================================================
// Aura инфраструктура (бывшая Dress Retro / NCUP инфраструктура)
// ============================================================================

class AuraLogger {
  const AuraLogger();

  void auraLogInfo(Object auraMessage) =>
      debugPrint('[DressRetroLogger] $auraMessage');

  void auraLogWarn(Object auraMessage) =>
      debugPrint('[DressRetroLogger/WARN] $auraMessage');

  void auraLogError(Object auraMessage) =>
      debugPrint('[DressRetroLogger/ERR] $auraMessage');
}

class AuraVault {
  static final AuraVault sharedInstance = AuraVault._internalConstructor();
  AuraVault._internalConstructor();
  factory AuraVault() => sharedInstance;

  final AuraLogger auraLoggerInstance = const AuraLogger();
}

// ============================================================================
// Константы (статистика/кеш) — строки в кавычках не меняем
// ============================================================================

const String auraMetrLoadedOnceKey = 'wheel_loaded_once';
const String auraMetrStatEndpoint = 'https://getgame.portalroullete.bar/stat';
const String auraMetrCachedFcmKey = 'wheel_cached_fcm';

// ============================================================================
// Утилиты: AuraKit (бывший NcupKit / DressRetroKit)
// ============================================================================

class AuraKit {
  static bool auraLooksLikeBareMail(Uri auraUri) {
    final String auraScheme = auraUri.scheme;
    if (auraScheme.isNotEmpty) return false;
    final String auraRaw = auraUri.toString();
    return auraRaw.contains('@') && !auraRaw.contains(' ');
  }

  static Uri auraToMailto(Uri auraUri) {
    final String auraFull = auraUri.toString();
    final List<String> auraBits = auraFull.split('?');
    final String auraWho = auraBits.first;
    final Map<String, String> auraQuery =
    auraBits.length > 1 ? Uri.splitQueryString(auraBits[1]) : <String, String>{};
    return Uri(
      scheme: 'mailto',
      path: auraWho,
      queryParameters: auraQuery.isEmpty ? null : auraQuery,
    );
  }

  static Uri auraGmailize(Uri auraMailUri) {
    final Map<String, String> auraQp = auraMailUri.queryParameters;
    final Map<String, String> auraParams = <String, String>{
      'view': 'cm',
      'fs': '1',
      if (auraMailUri.path.isNotEmpty) 'to': auraMailUri.path,
      if ((auraQp['subject'] ?? '').isNotEmpty) 'su': auraQp['subject']!,
      if ((auraQp['body'] ?? '').isNotEmpty) 'body': auraQp['body']!,
      if ((auraQp['cc'] ?? '').isNotEmpty) 'cc': auraQp['cc']!,
      if ((auraQp['bcc'] ?? '').isNotEmpty) 'bcc': auraQp['bcc']!,
    };
    return Uri.https('mail.google.com', '/mail/', auraParams);
  }

  static String auraDigitsOnly(String auraSource) =>
      auraSource.replaceAll(RegExp(r'[^0-9+]'), '');
}

// ============================================================================
// Сервис открытия ссылок: AuraLinker (бывший NcupLinker / DressRetroLinker)
// ============================================================================

class AuraLinker {
  static Future<bool> auraOpen(Uri auraUri) async {
    try {
      if (await launchUrl(
        auraUri,
        mode: LaunchMode.inAppBrowserView,
      )) {
        return true;
      }
      return await launchUrl(
        auraUri,
        mode: LaunchMode.externalApplication,
      );
    } catch (auraError) {
      debugPrint('DressRetroLinker error: $auraError; url=$auraUri');
      try {
        return await launchUrl(
          auraUri,
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        return false;
      }
    }
  }
}

// ============================================================================
// FCM Background Handler
// ============================================================================

@pragma('vm:entry-point')
Future<void> auraFcmBackgroundHandler(RemoteMessage auraMessage) async {
  debugPrint("Spin ID: ${auraMessage.messageId}");
  debugPrint("Spin Data: ${auraMessage.data}");
}

// ============================================================================
// AuraDeviceProfile (бывший NcupDeviceProfile / DressRetroDeviceProfile)
// ============================================================================

class AuraDeviceProfile {
  String? auraDeviceId;
  String? auraSessionId = 'wheel-one-off';
  String? auraPlatformKind;
  String? auraOsBuild;
  String? auraAppVersion;
  String? auraLocaleCode;
  String? auraTimezoneName;
  bool auraPushEnabled = true;

  Future<void> auraInitialize() async {
    final DeviceInfoPlugin auraInfoPlugin = DeviceInfoPlugin();

    if (Platform.isAndroid) {
      final AndroidDeviceInfo auraAndroidInfo =
      await auraInfoPlugin.androidInfo;
      auraDeviceId = auraAndroidInfo.id;
      auraPlatformKind = 'android';
      auraOsBuild = auraAndroidInfo.version.release;
    } else if (Platform.isIOS) {
      final IosDeviceInfo auraIosInfo = await auraInfoPlugin.iosInfo;
      auraDeviceId = auraIosInfo.identifierForVendor;
      auraPlatformKind = 'ios';
      auraOsBuild = auraIosInfo.systemVersion;
    }

    final PackageInfo auraPackageInfo = await PackageInfo.fromPlatform();
    auraAppVersion = auraPackageInfo.version;
    auraLocaleCode = Platform.localeName.split('_').first;
    auraTimezoneName = AuraTimezone.local.name;
    auraSessionId = 'wheel-${DateTime.now().millisecondsSinceEpoch}';
  }

  Map<String, dynamic> auraAsMap({String? auraFcmToken}) => <String, dynamic>{
    'fcm_token': auraFcmToken ?? 'missing_token',
    'device_id': auraDeviceId ?? 'missing_id',
    'app_name': 'joiler',
    'instance_id': auraSessionId ?? 'missing_session',
    'platform': auraPlatformKind ?? 'missing_system',
    'os_version': auraOsBuild ?? 'missing_build',
    'app_version': auraAppVersion ?? 'missing_app',
    'language': auraLocaleCode ?? 'en',
    'timezone': auraTimezoneName ?? 'UTC',
    'push_enabled': auraPushEnabled,
    "fthcashier": "true"
  };
}

// ============================================================================
// Мост для FCM токена: AuraFcmBridge (бывший NcupFcmBridge / DressRetroFcmBridge)
// ============================================================================

class AuraFcmBridge {
  final AuraLogger auraLog = const AuraLogger();
  String? auraToken;
  final List<void Function(String)> auraWaiters = <void Function(String)>[];

  String? get auraCurrentToken => auraToken;

  AuraFcmBridge() {
    const MethodChannel('com.example.fcm/token')
        .setMethodCallHandler((MethodCall auraCall) async {
      if (auraCall.method == 'setToken') {
        final String auraTokenString = auraCall.arguments as String;
        if (auraTokenString.isNotEmpty) {
          auraSetToken(auraTokenString);
        }
      }
    });

    auraRestoreToken();
  }

  Future<void> auraRestoreToken() async {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      final String? auraCached = auraPrefs.getString(auraMetrCachedFcmKey);
      if (auraCached != null && auraCached.isNotEmpty) {
        auraSetToken(auraCached, auraNotify: false);
      }
    } catch (_) {}
  }

  Future<void> auraPersistToken(String auraNewToken) async {
    try {
      final SharedPreferences auraPrefs = await SharedPreferences.getInstance();
      await auraPrefs.setString(auraMetrCachedFcmKey, auraNewToken);
    } catch (_) {}
  }

  void auraSetToken(
      String auraNewToken, {
        bool auraNotify = true,
      }) {
    auraToken = auraNewToken;
    auraPersistToken(auraNewToken);
    if (auraNotify) {
      for (final void Function(String) auraCallback
      in List<void Function(String)>.from(auraWaiters)) {
        try {
          auraCallback(auraNewToken);
        } catch (auraErr) {
          auraLog.auraLogWarn('fcm waiter error: $auraErr');
        }
      }
      auraWaiters.clear();
    }
  }

  Future<void> auraWaitForToken(
      Function(String auraTokenValue) auraOnToken,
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

      auraWaiters.add(auraOnToken);
    } catch (auraErr) {
      auraLog.auraLogError('wheelWaitToken error: $auraErr');
    }
  }
}

// ============================================================================
// AuraLoader — новый лоадер: две буквы, одна синяя, другая белая, пульсация
// ============================================================================

class AuraLoader extends StatefulWidget {
  const AuraLoader({Key? key}) : super(key: key);

  @override
  State<AuraLoader> createState() => _AuraLoaderState();
}

class _AuraLoaderState extends State<AuraLoader>
    with SingleTickerProviderStateMixin {
  late AnimationController auraController;
  late Animation<double> auraScaleBlue;
  late Animation<double> auraScaleWhite;
  late Animation<double> auraOpacityBlue;
  late Animation<double> auraOpacityWhite;

  static const Color auraBackgroundColor = Colors.black;

  @override
  void initState() {
    super.initState();

    auraController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    auraScaleBlue = Tween<double>(begin: 0.9, end: 1.1).animate(
      CurvedAnimation(parent: auraController, curve: Curves.easeInOut),
    );
    auraScaleWhite = Tween<double>(begin: 1.1, end: 0.9).animate(
      CurvedAnimation(parent: auraController, curve: Curves.easeInOut),
    );

    auraOpacityBlue = Tween<double>(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(parent: auraController, curve: Curves.easeInOut),
    );
    auraOpacityWhite = Tween<double>(begin: 1.0, end: 0.6).animate(
      CurvedAnimation(parent: auraController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    auraController.dispose();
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
    return Container(
      color: auraBackgroundColor,
      child: AnimatedBuilder(
        animation: auraController,
        builder: (BuildContext context, Widget? child) {
          final double phase = auraController.value * 2 * AuraMath.pi;

          return Stack(
            alignment: Alignment.center,
            children: [
              // Волновая аура вокруг букв
              Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.blue.withOpacity(0.08 + 0.12 * auraController.value),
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
                    color:
                    Colors.white.withOpacity(0.05 + 0.15 * (1 - auraController.value)),
                    width: 2,
                  ),
                ),
              ),
              // Буквы по центру: A (синяя) и A (белая)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildLetter(
                    letter: 'A',
                    color: Colors.blueAccent,
                    scale: auraScaleBlue,
                    opacity: auraOpacityBlue,
                  ),
                  const SizedBox(width: 8),
                  _buildLetter(
                    letter: 'A',
                    color: Colors.white,
                    scale: auraScaleWhite,
                    opacity: auraOpacityWhite,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

// ============================================================================
// Статистика (AuraFinalUrl / AuraPostStat) — строки не меняем
// ============================================================================

Future<String> auraFinalUrl(
    String auraStartUrl, {
      int auraMaxHops = 10,
    }) async {
  final HttpClient auraClient = HttpClient();

  try {
    Uri auraCurrentUri = Uri.parse(auraStartUrl);

    for (int auraI = 0; auraI < auraMaxHops; auraI++) {
      final HttpClientRequest auraRequest =
      await auraClient.getUrl(auraCurrentUri);
      auraRequest.followRedirects = false;
      final HttpClientResponse auraResponse = await auraRequest.close();

      if (auraResponse.isRedirect) {
        final String? auraLoc =
        auraResponse.headers.value(HttpHeaders.locationHeader);
        if (auraLoc == null || auraLoc.isEmpty) break;

        final Uri auraNextUri = Uri.parse(auraLoc);
        auraCurrentUri = auraNextUri.hasScheme
            ? auraNextUri
            : auraCurrentUri.resolveUri(auraNextUri);
        continue;
      }

      return auraCurrentUri.toString();
    }

    return auraCurrentUri.toString();
  } catch (auraError) {
    debugPrint('wheelFinalUrl error: $auraError');
    return auraStartUrl;
  } finally {
    auraClient.close(force: true);
  }
}

Future<void> auraPostStat({
  required String auraEvent,
  required int auraTimeStart,
  required String auraUrl,
  required int auraTimeFinish,
  required String auraAppSid,
  int? auraFirstPageTs,
}) async {
  try {
    final String auraResolvedUrl = await auraFinalUrl(auraUrl);
    final Map<String, dynamic> auraPayload = <String, dynamic>{
      'event': auraEvent,
      'timestart': auraTimeStart,
      'timefinsh': auraTimeFinish,
      'url': auraResolvedUrl,
      'appleID': '6755681349',
      'open_count': '$auraAppSid/$auraTimeStart',
    };

    debugPrint('wheelStat $auraPayload');

    final http.Response auraResp = await http.post(
      Uri.parse('$auraMetrStatEndpoint/$auraAppSid'),
      headers: <String, String>{
        'Content-Type': 'application/json',
      },
      body: jsonEncode(auraPayload),
    );

    debugPrint('wheelStat resp=${auraResp.statusCode} body=${auraResp.body}');
  } catch (auraError) {
    debugPrint('wheelPostStat error: $auraError');
  }
}

// ============================================================================
// WebView-экран: AuraTableView (бывший NcupTableView / DressRetroTableView)
// ============================================================================

class AuraTableView extends StatefulWidget with WidgetsBindingObserver {
  String auraStartingUrl;
  AuraTableView(this.auraStartingUrl, {super.key});

  @override
  State<AuraTableView> createState() => _AuraTableViewState(auraStartingUrl);
}

class _AuraTableViewState extends State<AuraTableView>
    with WidgetsBindingObserver {
  _AuraTableViewState(this.auraCurrentUrl);

  final AuraVault auraVaultInstance = AuraVault();

  late InAppWebViewController auraWebViewController;
  String? auraPushToken;
  final AuraDeviceProfile auraDeviceProfileInstance = AuraDeviceProfile();

  bool auraOverlayBusy = false;
  String auraCurrentUrl;
  DateTime? auraLastPausedAt;

  bool auraLoadedOnceSent = false;
  int? auraFirstPageTimestamp;
  int auraStartLoadTimestamp = 0;

  final Set<String> auraExternalHosts = <String>{
    't.me',
    'telegram.me',
    'telegram.dog',
    'wa.me',
    'api.whatsapp.com',
    'chat.whatsapp.com',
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

  final Set<String> auraExternalSchemes = <String>{
    'tg',
    'telegram',
    'whatsapp',
    'bnl',
    'fb-messenger',
    'sgnl',
    'tel',
    'mailto',
  };

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    FirebaseMessaging.onBackgroundMessage(auraFcmBackgroundHandler);

    auraFirstPageTimestamp = DateTime.now().millisecondsSinceEpoch;

    auraInitPushAndGetToken();
    auraDeviceProfileInstance.auraInitialize();
    auraWireForegroundPushHandlers();
    auraBindPlatformNotificationTap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState auraState) {
    if (auraState == AppLifecycleState.paused) {
      auraLastPausedAt = DateTime.now();
    }
    if (auraState == AppLifecycleState.resumed) {
      if (Platform.isIOS && auraLastPausedAt != null) {
        final DateTime auraNow = DateTime.now();
        final Duration auraDrift = auraNow.difference(auraLastPausedAt!);
        if (auraDrift > const Duration(minutes: 25)) {
          auraForceReloadToLobby();
        }
      }
      auraLastPausedAt = null;
    }
  }

  void auraForceReloadToLobby() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((Duration auraDuration) {
      if (!mounted) return;
      // Здесь можно вернуть в лобби (MafiaHarbor / CaptainHarbor / BillHarbor),
      // если нужно.
    });
  }

  // --------------------------------------------------------------------------
  // Push / FCM
  // --------------------------------------------------------------------------

  void auraWireForegroundPushHandlers() {
    FirebaseMessaging.onMessage.listen((RemoteMessage auraMsg) {
      if (auraMsg.data['uri'] != null) {
        auraNavigateTo(auraMsg.data['uri'].toString());
      } else {
        auraReturnToCurrentUrl();
      }
    });

    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage auraMsg) {
      if (auraMsg.data['uri'] != null) {
        auraNavigateTo(auraMsg.data['uri'].toString());
      } else {
        auraReturnToCurrentUrl();
      }
    });
  }

  void auraNavigateTo(String auraNewUrl) async {
    await auraWebViewController.loadUrl(
      urlRequest: URLRequest(url: WebUri(auraNewUrl)),
    );
  }

  void auraReturnToCurrentUrl() async {
    Future<void>.delayed(const Duration(seconds: 3), () {
      auraWebViewController.loadUrl(
        urlRequest: URLRequest(url: WebUri(auraCurrentUrl)),
      );
    });
  }

  Future<void> auraInitPushAndGetToken() async {
    final FirebaseMessaging auraFm = FirebaseMessaging.instance;
    await auraFm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    auraPushToken = await auraFm.getToken();
  }

  // --------------------------------------------------------------------------
  // Привязка канала: тап по уведомлению из native
  // --------------------------------------------------------------------------

  void auraBindPlatformNotificationTap() {
    MethodChannel('com.example.fcm/notification')
        .setMethodCallHandler((MethodCall auraCall) async {
      if (auraCall.method == "onNotificationTap") {
        final Map<String, dynamic> auraPayload =
        Map<String, dynamic>.from(auraCall.arguments);
        debugPrint("URI from platform tap: ${auraPayload['uri']}");
        final String? auraUriString = auraPayload["uri"]?.toString();
        if (auraUriString != null && !auraUriString.contains("Нет URI")) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute<Widget>(
              builder: (BuildContext auraContext) =>
                  AuraTableView(auraUriString),
            ),
                (Route<dynamic> auraRoute) => false,
          );
        }
      }
    });
  }

  // --------------------------------------------------------------------------
  // UI
  // --------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    auraBindPlatformNotificationTap();

    final bool auraIsDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: auraIsDark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: <Widget>[
            InAppWebView(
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
              ),
              initialUrlRequest: URLRequest(
                url: WebUri(auraCurrentUrl),
              ),
              onWebViewCreated: (InAppWebViewController auraController) {
                auraWebViewController = auraController;

                auraWebViewController.addJavaScriptHandler(
                  handlerName: 'onServerResponse',
                  callback: (List<dynamic> auraArgs) {
                    auraVaultInstance.auraLoggerInstance
                        .auraLogInfo("JS Args: $auraArgs");
                    try {
                      return auraArgs.reduce(
                              (dynamic auraV, dynamic auraE) => auraV + auraE);
                    } catch (_) {
                      return auraArgs.toString();
                    }
                  },
                );
              },
              onLoadStart: (
                  InAppWebViewController auraController,
                  Uri? auraUri,
                  ) async {
                auraStartLoadTimestamp = DateTime.now().millisecondsSinceEpoch;

                if (auraUri != null) {
                  if (AuraKit.auraLooksLikeBareMail(auraUri)) {
                    try {
                      await auraController.stopLoading();
                    } catch (_) {}
                    final Uri auraMailto = AuraKit.auraToMailto(auraUri);
                    await AuraLinker.auraOpen(
                      AuraKit.auraGmailize(auraMailto),
                    );
                    return;
                  }

                  final String auraScheme = auraUri.scheme.toLowerCase();
                  if (auraScheme != 'http' && auraScheme != 'https') {
                    try {
                      await auraController.stopLoading();
                    } catch (_) {}
                  }
                }
              },
              onLoadStop: (
                  InAppWebViewController auraController,
                  Uri? auraUri,
                  ) async {
                await auraController.evaluateJavascript(
                  source: "console.log('Hello from Roulette JS!');",
                );

                setState(() {
                  auraCurrentUrl = auraUri?.toString() ?? auraCurrentUrl;
                });

                Future<void>.delayed(const Duration(seconds: 20), () {
                  auraSendLoadedOnce();
                });
              },
              shouldOverrideUrlLoading: (
                  InAppWebViewController auraController,
                  NavigationAction auraNav,
                  ) async {
                final Uri? auraUri = auraNav.request.url;
                if (auraUri == null) {
                  return NavigationActionPolicy.ALLOW;
                }

                if (AuraKit.auraLooksLikeBareMail(auraUri)) {
                  final Uri auraMailto = AuraKit.auraToMailto(auraUri);
                  await AuraLinker.auraOpen(
                    AuraKit.auraGmailize(auraMailto),
                  );
                  return NavigationActionPolicy.CANCEL;
                }

                final String auraScheme = auraUri.scheme.toLowerCase();

                if (auraScheme == 'mailto') {
                  await AuraLinker.auraOpen(
                    AuraKit.auraGmailize(auraUri),
                  );
                  return NavigationActionPolicy.CANCEL;
                }

                if (auraScheme == 'tel') {
                  await launchUrl(
                    auraUri,
                    mode: LaunchMode.externalApplication,
                  );
                  return NavigationActionPolicy.CANCEL;
                }

                final String auraHost = auraUri.host.toLowerCase();
                final bool auraIsSocial =
                    auraHost.endsWith('facebook.com') ||
                        auraHost.endsWith('instagram.com') ||
                        auraHost.endsWith('twitter.com') ||
                        auraHost.endsWith('x.com');

                if (auraIsSocial) {
                  await AuraLinker.auraOpen(auraUri);
                  return NavigationActionPolicy.CANCEL;
                }

                if (auraIsExternalDestination(auraUri)) {
                  final Uri auraMapped = auraMapExternalToHttp(auraUri);
                  await AuraLinker.auraOpen(auraMapped);
                  return NavigationActionPolicy.CANCEL;
                }

                if (auraScheme != 'http' && auraScheme != 'https') {
                  return NavigationActionPolicy.CANCEL;
                }

                return NavigationActionPolicy.ALLOW;
              },
              onCreateWindow: (
                  InAppWebViewController auraController,
                  CreateWindowAction auraReq,
                  ) async {
                final Uri? auraUrl = auraReq.request.url;
                if (auraUrl == null) return false;

                if (AuraKit.auraLooksLikeBareMail(auraUrl)) {
                  final Uri auraMail = AuraKit.auraToMailto(auraUrl);
                  await AuraLinker.auraOpen(
                    AuraKit.auraGmailize(auraMail),
                  );
                  return false;
                }

                final String auraScheme = auraUrl.scheme.toLowerCase();

                if (auraScheme == 'mailto') {
                  await AuraLinker.auraOpen(
                    AuraKit.auraGmailize(auraUrl),
                  );
                  return false;
                }

                if (auraScheme == 'tel') {
                  await launchUrl(
                    auraUrl,
                    mode: LaunchMode.externalApplication,
                  );
                  return false;
                }

                final String auraHost = auraUrl.host.toLowerCase();
                final bool auraIsSocial =
                    auraHost.endsWith('facebook.com') ||
                        auraHost.endsWith('instagram.com') ||
                        auraHost.endsWith('twitter.com') ||
                        auraHost.endsWith('x.com');

                if (auraIsSocial) {
                  await AuraLinker.auraOpen(auraUrl);
                  return false;
                }

                if (auraIsExternalDestination(auraUrl)) {
                  final Uri auraMapped = auraMapExternalToHttp(auraUrl);
                  await AuraLinker.auraOpen(auraMapped);
                  return false;
                }

                if (auraScheme == 'http' || auraScheme == 'https') {
                  auraController.loadUrl(
                    urlRequest: URLRequest(url: WebUri(auraUrl.toString())),
                  );
                }

                return false;
              },
            ),
            if (auraOverlayBusy)
              const Positioned.fill(
                child: AuraLoader(), // новый loader с двумя буквами
              ),
          ],
        ),
      ),
    );
  }

  // ========================================================================
  // Внешние “столы” (протоколы/мессенджеры/соцсети)
  // ========================================================================

  bool auraIsExternalDestination(Uri auraUri) {
    final String auraScheme = auraUri.scheme.toLowerCase();
    if (auraExternalSchemes.contains(auraScheme)) {
      return true;
    }

    if (auraScheme == 'http' || auraScheme == 'https') {
      final String auraHost = auraUri.host.toLowerCase();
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

  Uri auraMapExternalToHttp(Uri auraUri) {
    final String auraScheme = auraUri.scheme.toLowerCase();

    if (auraScheme == 'tg' || auraScheme == 'telegram') {
      final Map<String, String> auraQp = auraUri.queryParameters;
      final String? auraDomain = auraQp['domain'];
      if (auraDomain != null && auraDomain.isNotEmpty) {
        return Uri.https('t.me', '/$auraDomain', <String, String>{
          if (auraQp['start'] != null) 'start': auraQp['start']!,
        });
      }
      final String auraPath = auraUri.path.isNotEmpty ? auraUri.path : '';
      return Uri.https(
        't.me',
        '/$auraPath',
        auraUri.queryParameters.isEmpty ? null : auraUri.queryParameters,
      );
    }

    if (auraScheme == 'whatsapp') {
      final Map<String, String> auraQp = auraUri.queryParameters;
      final String? auraPhone = auraQp['phone'];
      final String? auraText = auraQp['text'];
      if (auraPhone != null && auraPhone.isNotEmpty) {
        return Uri.https(
          'wa.me',
          '/${AuraKit.auraDigitsOnly(auraPhone)}',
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

    if (auraScheme == 'bnl') {
      final String auraNewPath = auraUri.path.isNotEmpty ? auraUri.path : '';
      return Uri.https(
        'bnl.com',
        '/$auraNewPath',
        auraUri.queryParameters.isEmpty ? null : auraUri.queryParameters,
      );
    }

    return auraUri;
  }

  Future<void> auraSendLoadedOnce() async {
    if (auraLoadedOnceSent) {
      debugPrint('Wheel Loaded already sent, skip');
      return;
    }

    final int auraNow = DateTime.now().millisecondsSinceEpoch;

    // тут, как и было, можешь добавить auraPostStat при необходимости

    auraLoadedOnceSent = true;
  }
}