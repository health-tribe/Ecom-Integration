import 'package:flutter/material.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:webview_flutter/webview_flutter.dart';

class WebViewprogram extends StatefulWidget {
  const WebViewprogram({super.key});

  @override
  State<WebViewprogram> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewprogram> {
  late final WebViewController _controller;
  bool _isLoading = true;
  double _loadingProgress = 0;
  bool _canGoBack = false;
  bool _hasError = false;

  // ============================================================
  // 🔗 CHANGE THIS URL TO YOUR WEB PORTAL URL
  // ============================================================
  static const String _portalUrl = 'https://www.healthtribe.co.in/programs';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (int progress) {
            setState(() {
              _loadingProgress = progress / 100;
            });
          },
          onPageStarted: (String url) {
            setState(() {
              _isLoading = true;
              _hasError = false;
            });
          },

          // onPageFinished: (String url) async {
          //   //  Print the actual URL that loaded
          //   debugPrint(' Page loaded: $url');

          //   // Print HTTP status
          //   final title = await _controller.getTitle();
          //   debugPrint(' Page title: $title');

          //   final canGoBack = await _controller.canGoBack();
          //   setState(() {
          //     _isLoading = false;
          //     _canGoBack = canGoBack;
          //   });
          // },
          onPageFinished: (String url) async {
            debugPrint("Loaded URL: $url");

            // If user is redirected to login/auth page, redirect back to programs
            if (url.contains('/auth') || url.contains('/login')) {
              await _controller.loadRequest(
                Uri.parse('https://www.healthtribe.co.in/programs'),
              );
              return;
            }

            final canGoBack = await _controller.canGoBack();

            setState(() {
              _isLoading = false;
              _canGoBack = canGoBack;
            });
          },
          // onNavigationRequest: (NavigationRequest request) {
          //   // Optional: Block navigation to external domains
          //   // if (!request.url.startsWith(_portalUrl)) {
          //   //   return NavigationDecision.prevent;
          //   // }
          //   return NavigationDecision.navigate;
          // },
          // onWebResourceError: (WebResourceError error) {
          //   debugPrint('Web error: ${error.description}');
          // },

          // 🔥 HANDLE HTTP ERRORS (404, 500 etc.)
          onHttpError: (HttpResponseError error) {
            setState(() {
              _hasError = true;
              _isLoading = false;
            });
          },

          onWebResourceError: (WebResourceError error) {
            debugPrint('Web error: ${error.description}');
            setState(() {
              _hasError = true;
              _isLoading = false;
            });
          },
        ),
      )
      // ..setUserAgent('HealthTribeApp/1.0')
      // Custom user-agent (optional)
      ..loadRequest(Uri.parse(_portalUrl));
  }

  Future<bool> _onWillPop() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      return false; // Don't exit app, go back in WebView
    }
    return true; // Exit app if no web history
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop) {
          if (await _controller.canGoBack()) {
            await _controller.goBack();
            final canGoBack = await _controller.canGoBack();
            setState(() {
              _canGoBack = canGoBack;
            });
          }
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              WebViewWidget(controller: _controller),

              // Loading progress indicator
              if (_isLoading)
                LinearProgressIndicator(
                  value: _loadingProgress,
                  backgroundColor: Colors.grey[200],
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Color(0xFF2E7D32),
                  ),
                ),

              // Error overlay with retry button
              if (_hasError)
                Container(
                  color: Colors.white,
                  child: ApiErrorState(
                    onRetry: () {
                      setState(() {
                        _hasError = false;
                        _isLoading = true;
                      });
                      _controller.reload();
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
