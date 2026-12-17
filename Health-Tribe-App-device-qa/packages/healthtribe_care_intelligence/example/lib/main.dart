import 'dart:async';

import 'package:flutter/material.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

void main() {
  runApp(const CareIntelligenceExampleApp());
}

class CareIntelligenceExampleApp extends StatefulWidget {
  const CareIntelligenceExampleApp({super.key});

  @override
  State<CareIntelligenceExampleApp> createState() =>
      _CareIntelligenceExampleAppState();
}

class _CareIntelligenceExampleAppState
    extends State<CareIntelligenceExampleApp> {
  late final CareIntelligenceCoordinator _coordinator;
  late final CareIntelligenceController _controller;
  final TextEditingController _textController = TextEditingController(
    text:
        'Payment cut gaya but order HT10248 confirm nahi hua UTR 435019283746',
  );

  @override
  void initState() {
    super.initState();
    _coordinator = CareIntelligenceCoordinator(
      config: const CareIntelligenceConfig(
        flags: CareIntelligenceFeatureFlags.allEnabled,
      ),
      languageAdapter: MlKitLanguageIdAdapter(),
      ocrAdapter: MlKitTextRecognitionAdapter(),
      barcodeAdapter: MlKitBarcodeScannerAdapter(),
    );
    const demoScope = CareSessionScope(
      accountId: 'example-demo-user',
      sessionEpoch: 1,
      preferredLocale: 'en-IN',
    );
    unawaited(_coordinator.setAuthenticatedSession(demoScope));
    _controller = CareIntelligenceController(
      coordinator: _coordinator,
      initialScope: demoScope,
    );
  }

  @override
  void dispose() {
    _textController.dispose();
    _controller.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Care Intelligence V1.0 Demo',
      theme: ThemeData(
        colorSchemeSeed: CareIntelligenceUiPalette.primary,
        useMaterial3: true,
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Health Tribe Care Intelligence')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _textController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Customer Care Message (EN / HI / Hinglish)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => _controller.analyzeText(_textController.text),
                child: const Text('Analyze On-Device'),
              ),
              const SizedBox(height: 16),
              CareIntelligenceAssistantCard(controller: _controller),
            ],
          ),
        ),
      ),
    );
  }
}
