import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../data/models/commerce_models.dart';

/// Opens Razorpay Standard Checkout in test mode (`rzp_test_*`) using [webview_flutter].
class RazorpayCheckoutPage extends StatefulWidget {
  const RazorpayCheckoutPage({
    super.key,
    required this.orderId,
    required this.amountPaise,
    required this.currency,
    required this.keyId,
    this.prefillName,
    this.prefillContact,
  });

  final String orderId;
  final int amountPaise;
  final String currency;
  final String keyId;
  final String? prefillName;
  final String? prefillContact;

  @override
  State<RazorpayCheckoutPage> createState() => _RazorpayCheckoutPageState();
}

class _RazorpayCheckoutPageState extends State<RazorpayCheckoutPage> {
  WebViewController? _controller;
  bool _loading = true;
  bool _resolved = false;
  String? _unsupportedReason;

  @override
  void initState() {
    super.initState();
    if (!widget.keyId.startsWith('rzp_test_')) {
      _unsupportedReason = 'Only Razorpay test mode (rzp_test_*) is allowed.';
      _loading = false;
      return;
    }
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      _unsupportedReason =
          'Razorpay WebView checkout is available on Android and iOS devices.';
      _loading = false;
      return;
    }

    final optionsJson = jsonEncode({
      'key': widget.keyId,
      'amount': widget.amountPaise,
      'currency': widget.currency,
      'order_id': widget.orderId,
      'name': 'HealthTribe',
      'description': 'HealthTribe Order Payment (Test Mode)',
      if ((widget.prefillName ?? '').isNotEmpty ||
          (widget.prefillContact ?? '').isNotEmpty)
        'prefill': {
          if ((widget.prefillName ?? '').isNotEmpty) 'name': widget.prefillName,
          if ((widget.prefillContact ?? '').isNotEmpty)
            'contact': widget.prefillContact,
        },
      'theme': {'color': '#14AE5C'},
    });

    final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <script src="https://checkout.razorpay.com/v1/checkout.js"></script>
</head>
<body style="margin:0;padding:24px;font-family:sans-serif;background:#f7f8fa;color:#111;">
  <p id="status" style="text-align:center;margin-top:40px;">Opening Razorpay Test Checkout…</p>
  <script>
    (function() {
      function send(payload) {
        if (window.RazorpayBridge && window.RazorpayBridge.postMessage) {
          window.RazorpayBridge.postMessage(JSON.stringify(payload));
        }
      }
      try {
        var opts = $optionsJson;
        opts.handler = function(res) {
          send({
            event: 'success',
            razorpay_payment_id: res.razorpay_payment_id,
            razorpay_order_id: res.razorpay_order_id,
            razorpay_signature: res.razorpay_signature
          });
        };
        opts.modal = {
          ondismiss: function() {
            send({ event: 'cancelled' });
          }
        };
        if (typeof Razorpay === 'undefined') {
          send({ event: 'pending', message: 'Razorpay checkout script unavailable' });
          return;
        }
        var rzp = new Razorpay(opts);
        rzp.on('payment.failed', function(resp) {
          var err = (resp && resp.error) || {};
          send({
            event: 'failed',
            error_code: err.code || 'PAYMENT_FAILED',
            error_description: err.description || 'Payment failed'
          });
        });
        rzp.open();
      } catch (e) {
        send({ event: 'pending', message: String(e) });
      }
    })();
  </script>
</body>
</html>
''';

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'RazorpayBridge',
        onMessageReceived: (message) => _handleBridgeMessage(message.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (!_resolved && error.isForMainFrame == true) {
              _finish(
                RazorpayCheckoutOutcome.pending(
                  message: error.description,
                ),
              );
            }
          },
        ),
      )
      ..loadHtmlString(html, baseUrl: 'https://checkout.razorpay.com');

    _controller = controller;
  }

  void _handleBridgeMessage(String raw) {
    if (_resolved) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final event = decoded['event']?.toString();
      switch (event) {
        case 'success':
          _finish(
            RazorpayCheckoutOutcome.success(
              orderId: (decoded['razorpay_order_id'] ?? widget.orderId).toString(),
              paymentId: (decoded['razorpay_payment_id'] ?? '').toString(),
              signature: (decoded['razorpay_signature'] ?? '').toString(),
            ),
          );
          break;
        case 'failed':
          _finish(
            RazorpayCheckoutOutcome.failed(
              errorCode: decoded['error_code']?.toString(),
              errorMessage: decoded['error_description']?.toString(),
            ),
          );
          break;
        case 'cancelled':
          _finish(const RazorpayCheckoutOutcome.cancelled());
          break;
        default:
          _finish(
            RazorpayCheckoutOutcome.pending(
              message: decoded['message']?.toString(),
            ),
          );
      }
    } catch (_) {
      _finish(const RazorpayCheckoutOutcome.pending());
    }
  }

  void _finish(RazorpayCheckoutOutcome outcome) {
    if (_resolved || !mounted) return;
    _resolved = true;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _finish(const RazorpayCheckoutOutcome.cancelled());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Razorpay Test Payment'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => _finish(const RazorpayCheckoutOutcome.cancelled()),
          ),
        ),
        body: _unsupportedReason != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.info_outline, size: 44),
                      const SizedBox(height: 12),
                      Text(
                        _unsupportedReason!,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () =>
                            _finish(const RazorpayCheckoutOutcome.pending()),
                        child: const Text('Check payment status'),
                      ),
                    ],
                  ),
                ),
              )
            : Stack(
                children: [
                  if (_controller != null)
                    WebViewWidget(controller: _controller!),
                  if (_loading)
                    const Center(child: CircularProgressIndicator()),
                ],
              ),
      ),
    );
  }
}
