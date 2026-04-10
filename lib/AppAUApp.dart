import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'main.dart';

class AuraHelpLite extends StatefulWidget {
  const AuraHelpLite({super.key});

  @override
  State<AuraHelpLite> createState() => _AuraHelpLiteState();
}

class _AuraHelpLiteState extends State<AuraHelpLite> {
  InAppWebViewController? auraWebViewController;
  bool auraLoading = true;
  Timer? auraLoaderTimer;

  Future<bool> auraGoBackInWebViewIfPossible() async {
    if (auraWebViewController == null) return false;
    try {
      final bool auraCanBack = await auraWebViewController!.canGoBack();
      if (auraCanBack) {
        await auraWebViewController!.goBack();
        return true;
      }
    } catch (_) {}
    return false;
  }

  @override
  void initState() {
    super.initState();

    // Автоматически скрываем лоадер через 7 секунд
    auraLoaderTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      setState(() {
        auraLoading = false;
      });
    });
  }

  @override
  void dispose() {
    auraLoaderTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        final bool auraHandled = await auraGoBackInWebViewIfPossible();
        return auraHandled ? false : false;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: <Widget>[
              InAppWebView(
                initialFile: 'assets/au.html',
                initialSettings:  InAppWebViewSettings(
                  javaScriptEnabled: true,
                  supportZoom: false,
                  disableHorizontalScroll: false,
                  disableVerticalScroll: false,
                  transparentBackground: true,
                  mediaPlaybackRequiresUserGesture: false,
                  disableDefaultErrorPage: true,
                  allowsInlineMediaPlayback: true,
                  allowsPictureInPictureMediaPlayback: true,
                  useOnDownloadStart: true,
                  javaScriptCanOpenWindowsAutomatically: true,
                ),
                onWebViewCreated:
                    (InAppWebViewController auraController) {
                  auraWebViewController = auraController;
                },
                onLoadStart: (
                    InAppWebViewController auraController,
                    Uri? auraUrl,
                    ) {
                  setState(() => auraLoading = true);
                },
                onLoadStop: (
                    InAppWebViewController auraController,
                    Uri? auraUrl,
                    ) async {
                  // Если страница успела загрузиться раньше 7 секунд — тоже убираем лоадер
                  if (!mounted) return;
                  setState(() => auraLoading = false);
                },
                onLoadError: (
                    InAppWebViewController auraController,
                    Uri? auraUrl,
                    int auraCode,
                    String auraMessage,
                    ) {
                  if (!mounted) return;
                  setState(() => auraLoading = false);
                },
              ),
              if (auraLoading)
                const Positioned.fill(
                  child: IgnorePointer(
                    ignoring: true,
                    child: AuraLoader(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// Aura loader: две буквы — одна синяя, другая белая, по центру, с пульсацией
// на чёрном фоне. Лоадер снимается через 7 секунд таймером в AuraHelpLite.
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

  Widget _buildAuraLetter({
    required String auraLetter,
    required Color auraColor,
    required Animation<double> auraScale,
    required Animation<double> auraOpacity,
  }) {
    return ScaleTransition(
      scale: auraScale,
      child: FadeTransition(
        opacity: auraOpacity,
        child: Text(
          auraLetter,
          style: TextStyle(
            fontSize: 64,
            fontWeight: FontWeight.w700,
            color: auraColor,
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
                    color:
                    Colors.blue.withOpacity(0.08 + 0.12 * auraController.value),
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
                    color: Colors.white
                        .withOpacity(0.05 + 0.15 * (1 - auraController.value)),
                    width: 2,
                  ),
                ),
              ),
              // Две буквы: первая синяя, вторая белая
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildAuraLetter(
                    auraLetter: 'A',
                    auraColor: Colors.blueAccent,
                    auraScale: auraScaleBlue,
                    auraOpacity: auraOpacityBlue,
                  ),
                  const SizedBox(width: 8),
                  _buildAuraLetter(
                    auraLetter: 'A',
                    auraColor: Colors.white,
                    auraScale: auraScaleWhite,
                    auraOpacity: auraOpacityWhite,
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