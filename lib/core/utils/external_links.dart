import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';

/// Canonical external URLs and helpers for opening AIR Robotics web pages
/// in the device's default external browser.
class ExternalLinks {
  ExternalLinks._();

  static const String homeUrl = 'https://air-robotics.ai/';
  static const String fabricaDocsUrl = 'https://air-robotics.ai/docs/fabrica/';

  /// Optional test hook to intercept external URL launches in widget tests.
  @visibleForTesting
  static Future<bool> Function(Uri uri)? debugLaunchOverride;

  /// Resolves the documentation URL for a robot based on its profile, model,
  /// or display name, falling back to [homeUrl] for generic robots.
  static String docsUrlForRobot({
    String? modelNumber,
    String? name,
    String? profileDocsUrl,
  }) {
    if (profileDocsUrl != null && profileDocsUrl.trim().isNotEmpty) {
      return profileDocsUrl.trim();
    }
    final model = (modelNumber ?? '').toLowerCase();
    final robotName = (name ?? '').toLowerCase();
    if (model.contains('fabrica') || robotName.contains('fabrica')) {
      return fabricaDocsUrl;
    }
    return homeUrl;
  }

  /// Opens [url] in the system's default external browser.
  static Future<bool> openExternal(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;

    try {
      final launched = debugLaunchOverride != null
          ? await debugLaunchOverride!(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);

      if (!launched && context.mounted) {
        _showLaunchError(context, url);
      }
      return launched;
    } catch (_) {
      if (context.mounted) {
        _showLaunchError(context, url);
      }
      return false;
    }
  }

  static void _showLaunchError(BuildContext context, String url) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Could not open $url'),
        backgroundColor: AppColors.of(context).crimson,
      ),
    );
  }
}
