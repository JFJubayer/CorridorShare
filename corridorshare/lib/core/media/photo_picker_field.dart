import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A photo slot: empty until the user takes or chooses a photo, then a
/// preview that can be replaced or removed.
///
/// The parent owns the photo. [onChanged] reports a new photo, or null when
/// it is removed; [onError] reports why a photo could not be picked.
/// Cancelling the picker reports nothing.
class PhotoPickerField extends ConsumerStatefulWidget {
  const PhotoPickerField({
    required this.image,
    required this.onChanged,
    required this.onError,
    this.emptyHint,
    this.enabled = true,
    super.key,
  });

  final PickedImage? image;
  final ValueChanged<PickedImage?> onChanged;
  final ValueChanged<String> onError;

  /// Shown in the empty slot to say what the photo should show.
  final String? emptyHint;

  /// When false the photo can be seen but not changed.
  final bool enabled;

  @override
  ConsumerState<PhotoPickerField> createState() => _PhotoPickerFieldState();
}

class _PhotoPickerFieldState extends ConsumerState<PhotoPickerField> {
  bool _picking = false;

  Future<void> _pick(PhotoSource source) async {
    if (_picking) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _picking = true);
    try {
      final picked =
          await ref.read(imagePickerServiceProvider).pickImage(source);
      if (mounted && picked != null) {
        widget.onChanged(picked);
      }
    } catch (error) {
      if (mounted) {
        widget.onError(error is Failure ? error.message : l10n.photoPickFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _picking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final image = widget.image;
    final canChange = widget.enabled && !_picking;
    final supportsCamera = ref.watch(imagePickerServiceProvider).supportsCamera;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          height: 160,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: image == null
              ? _PhotoPlaceholder(
                  icon: Icons.add_a_photo_outlined,
                  text: widget.emptyHint,
                )
              : Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    Image.memory(
                      image.bytes,
                      key: const Key('pickedPhotoPreview'),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stackTrace) =>
                          _PhotoPlaceholder(
                        icon: Icons.image_outlined,
                        text: l10n.photoPreviewUnavailable,
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: IconButton.filledTonal(
                        key: const Key('removePhotoButton'),
                        tooltip: l10n.photoRemoveAction,
                        onPressed:
                            canChange ? () => widget.onChanged(null) : null,
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: <Widget>[
            if (supportsCamera)
              OutlinedButton.icon(
                key: const Key('takePhotoButton'),
                onPressed: canChange ? () => _pick(PhotoSource.camera) : null,
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: Text(
                  image == null ? l10n.photoTakeAction : l10n.photoRetakeAction,
                ),
              ),
            OutlinedButton.icon(
              key: const Key('choosePhotoButton'),
              onPressed: canChange ? () => _pick(PhotoSource.gallery) : null,
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: Text(
                image == null
                    ? l10n.photoChooseAction
                    : l10n.photoChooseAnotherAction,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder({required this.icon, this.text});

  final IconData icon;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 36, color: theme.colorScheme.onSurfaceVariant),
            if (text != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                text!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
