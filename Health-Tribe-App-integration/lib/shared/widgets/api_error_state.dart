import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';

import 'package:health_tribe_app/core/models/bug_report_model.dart';
import 'package:health_tribe_app/core/models/error_page_content.dart';
import 'package:health_tribe_app/core/services/error_page_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/issue_reporting_page.dart';

class ApiErrorState extends StatefulWidget {
  static const String defaultMessage = 'Page not found. Skill issue honestly.';
  static const String defaultAsset =
      'assets/images/Man working in Under Construction site 1.svg';

  final String message;
  final String actionLabel;
  final String? apiEndpoint;
  final String? errorMessage;
  final int? statusCode;
  final VoidCallback? onRetry;

  const ApiErrorState({
    super.key,
    this.message = defaultMessage,
    this.actionLabel = 'Retry',
    this.apiEndpoint,
    this.errorMessage,
    this.statusCode,
    this.onRetry,
  });

  @override
  State<ApiErrorState> createState() => _ApiErrorStateState();
}

class _ApiErrorStateState extends State<ApiErrorState> {
  late final Future<ErrorPageContent?> _errorPageFuture;

  @override
  void initState() {
    super.initState();
    _errorPageFuture = ErrorPageService.getRandomErrorPage();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ErrorPageContent?>(
      future: _errorPageFuture,
      builder: (context, snapshot) {
        final page = snapshot.data;
        return _ApiErrorLayout(
          message: page?.message ?? widget.message,
          actionLabel: page?.actionLabel ?? widget.actionLabel,
          imageUrl: page?.imageUrl,
          apiEndpoint: widget.apiEndpoint,
          errorMessage: widget.errorMessage ?? widget.message,
          statusCode: widget.statusCode,
          onRetry: widget.onRetry,
        );
      },
    );
  }
}

class _ApiErrorLayout extends StatelessWidget {
  final String message;
  final String actionLabel;
  final String? imageUrl;
  final String? apiEndpoint;
  final String? errorMessage;
  final int? statusCode;
  final VoidCallback? onRetry;

  const _ApiErrorLayout({
    required this.message,
    required this.actionLabel,
    this.imageUrl,
    this.apiEndpoint,
    this.errorMessage,
    this.statusCode,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Center(
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: _ErrorPageImage(imageUrl: imageUrl),
            ),
            const SizedBox(height: 24),
            Text(
              message.trim().isEmpty ? ApiErrorState.defaultMessage : message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                height: 1.6,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                if (_canReportBug)
                  OutlinedButton.icon(
                    onPressed: () => _openBugReport(context),
                    icon: const Icon(Icons.bug_report_outlined),
                    label: const Text('Report'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => CustomerSupportNavigator.openWithContext(
                    context,
                    surface: SupportEntrySurface.apiErrorFallback,
                    entryContext: (apiEndpoint?.trim().isNotEmpty ?? false)
                        ? CareContext(
                            entityType: 'GENERAL',
                            entityId: 'api-error',
                            label: 'App support',
                            status: statusCode?.toString(),
                            metadata: {'api_endpoint': apiEndpoint!.trim()},
                          )
                        : null,
                  ),
                  icon: const Icon(Icons.support_agent_rounded),
                  label: const Text('Get Support'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  bool get _canReportBug =>
      (apiEndpoint?.trim().isNotEmpty ?? false) ||
      (errorMessage?.trim().isNotEmpty ?? false);

  Future<void> _openBugReport(BuildContext context) async {
    final description = [
      if ((apiEndpoint ?? '').trim().isNotEmpty) 'API: ${apiEndpoint!.trim()}',
      if ((errorMessage ?? '').trim().isNotEmpty)
        'Error: ${errorMessage!.trim()}',
      if (statusCode != null) 'Status code: $statusCode',
      'Page message: ${message.trim()}',
    ].join('\n');

    final deviceInfo = [
      'Platform: ${defaultTargetPlatform.name}',
      'Reported from: error screen',
    ].join('\n');

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => IssueReportingPage(
          initialTitle: (apiEndpoint?.trim().isNotEmpty ?? false)
              ? 'API Error: ${apiEndpoint!.trim()}'
              : 'App Error',
          initialDescription: description,
          initialDeviceInfo: deviceInfo,
          initialApiEndpoint: apiEndpoint,
          initialErrorMessage: errorMessage ?? message,
          initialStatusCode: statusCode,
          initialCategory: BugReportCategory.crash,
          initialPriority: BugReportPriority.high,
        ),
      ),
    );
  }
}

class _ErrorPageImage extends StatelessWidget {
  final String? imageUrl;

  const _ErrorPageImage({this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final url = imageUrl?.trim() ?? '';
    if (url.isEmpty) {
      return SvgPicture.asset(ApiErrorState.defaultAsset, fit: BoxFit.contain);
    }

    if (url.toLowerCase().split('?').first.endsWith('.svg')) {
      return SvgPicture.network(
        url,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => _fallback(),
      );
    }

    if (_isLottieUrl(url)) {
      return Lottie.network(
        url,
        fit: BoxFit.contain,
        repeat: true,
        decoder: _isDotLottieUrl(url) ? _decodeDotLottie : null,
        errorBuilder: (_, __, ___) => _fallback(),
      );
    }

    return Image.network(
      url,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => _fallback(),
    );
  }

  Widget _fallback() {
    return SvgPicture.asset(ApiErrorState.defaultAsset, fit: BoxFit.contain);
  }
}

String _normalizedMediaPath(String url) =>
    url.trim().toLowerCase().split('?').first;

bool _isLottieUrl(String url) {
  final path = _normalizedMediaPath(url);
  return path.endsWith('.json') || path.endsWith('.lottie');
}

bool _isDotLottieUrl(String url) =>
    _normalizedMediaPath(url).endsWith('.lottie');

Future<LottieComposition?> _decodeDotLottie(List<int> bytes) async {
  return LottieComposition.decodeZip(
    bytes,
    filePicker: (files) {
      dynamic animationJson;
      dynamic fallbackJson;
      dynamic manifestJson;

      for (final file in files) {
        final fileName = file.name.toString().toLowerCase();
        if (!fileName.endsWith('.json')) continue;

        final isManifest = fileName.endsWith('manifest.json');
        final isAnimationPath =
            fileName.contains('/animations/') ||
            fileName.startsWith('animations/') ||
            fileName.contains('/a/') ||
            fileName.startsWith('a/');

        if (isManifest) {
          manifestJson ??= file;
        } else if (isAnimationPath) {
          animationJson ??= file;
        } else {
          fallbackJson ??= file;
        }
      }

      return animationJson ?? fallbackJson ?? manifestJson;
    },
  );
}
