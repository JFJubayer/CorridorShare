import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';

/// Whether [url] is a web address a photo can be loaded from.
///
/// Deliveries confirmed before photos were uploaded hold placeholder text in
/// their photo field, which is not.
bool isNetworkPhotoUrl(String? url) {
  if (url == null) {
    return false;
  }
  final Uri? uri = Uri.tryParse(url.trim());
  return uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty;
}

/// A photo loaded from [url] that opens larger in a dialog when tapped.
class NetworkPhotoThumbnail extends StatelessWidget {
  const NetworkPhotoThumbnail({
    required this.url,
    this.height = 160,
    super.key,
  });

  final String url;
  final double height;

  void _openFullPhoto(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => _FullPhotoDialog(url: url),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    return Semantics(
      button: true,
      label: l10n.photoViewAction,
      child: GestureDetector(
        onTap: () => _openFullPhoto(context),
        child: Container(
          height: height,
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Image.network(
            url,
            fit: BoxFit.cover,
            loadingBuilder: _loadingBuilder,
            errorBuilder: _errorBuilder,
          ),
        ),
      ),
    );
  }
}

class _FullPhotoDialog extends StatelessWidget {
  const _FullPhotoDialog({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(16),
      child: Stack(
        children: <Widget>[
          InteractiveViewer(
            child: Image.network(
              url,
              fit: BoxFit.contain,
              // Until the photo's own size is known the dialog needs one.
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : SizedBox(
                      height: 240,
                      child: _loadingBuilder(context, child, progress),
                    ),
              errorBuilder: (context, error, stack) => SizedBox(
                height: 240,
                child: _errorBuilder(context, error, stack),
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton.filledTonal(
              key: const Key('closePhotoDialogButton'),
              tooltip: l10n.photoCloseAction,
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _loadingBuilder(
  BuildContext context,
  Widget child,
  ImageChunkEvent? progress,
) {
  if (progress == null) {
    return child;
  }
  final int? total = progress.expectedTotalBytes;
  return Center(
    child: CircularProgressIndicator(
      strokeWidth: 2,
      value: total == null ? null : progress.cumulativeBytesLoaded / total,
    ),
  );
}

Widget _errorBuilder(BuildContext context, Object error, StackTrace? stack) {
  final theme = Theme.of(context);
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.broken_image_outlined,
            size: 32,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 6),
          Text(
            AppLocalizations.of(context).photoLoadFailed,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}
