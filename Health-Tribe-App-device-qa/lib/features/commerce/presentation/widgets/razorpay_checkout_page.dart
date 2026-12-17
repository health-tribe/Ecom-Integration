import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/config/env.dart';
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
  String _selectedSimMethod = 'UPI · success@razorpay';

  bool get _isQaSimulator =>
      Env.isDev && widget.keyId == 'rzp_test_healthtribe_qa';

  @override
  void initState() {
    super.initState();
    if (_isQaSimulator) {
      _loading = false;
      return;
    }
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

  Widget _buildQaSimulator() {
    final rupees = (widget.amountPaise / 100).toStringAsFixed(2);
    const methods = [
      'UPI · success@razorpay',
      'Card · Visa •••• 1111',
      'Netbanking · HDFC Bank',
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF0C2340),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Razorpay Test Gateway (QA Simulator)',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '₹$rupees',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Order: ${widget.orderId} · Key: ${widget.keyId}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Select Simulated Payment Method',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 8),
            for (final method in methods)
              RadioListTile<String>(
                value: method,
                groupValue: _selectedSimMethod,
                activeColor: const Color(0xFF14AE5C),
                title: Text(method),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedSimMethod = val);
                },
              ),
            const Spacer(),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF14AE5C),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () {
                final ts = DateTime.now().millisecondsSinceEpoch;
                _finish(
                  RazorpayCheckoutOutcome.success(
                    orderId: widget.orderId,
                    paymentId: 'pay_qa_$ts',
                    signature: 'sig_qa_${widget.orderId}_$ts',
                  ),
                );
              },
              child: Text('Simulate Payment Success (₹$rupees)'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                side: const BorderSide(color: Colors.redAccent),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () => _finish(
                const RazorpayCheckoutOutcome.failed(
                  errorCode: 'QA_SIMULATED_FAILURE',
                  errorMessage: 'Simulated payment failure in Razorpay QA mode.',
                ),
              ),
              child: const Text('Simulate Payment Failure'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _finish(const RazorpayCheckoutOutcome.cancelled()),
              child: const Text('Cancel Payment'),
            ),
          ],
        ),
      ),
    );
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
        body: _isQaSimulator
            ? _buildQaSimulator()
            : _unsupportedReason != null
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
