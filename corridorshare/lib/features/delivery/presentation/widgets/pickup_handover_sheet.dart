import 'package:corridorshare/core/di/injection.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:corridorshare/core/media/photo_picker_field.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery.dart';
import 'package:corridorshare/features/delivery/presentation/providers/delivery_providers.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The traveller's pickup step: a photo of the parcel as received, a short
/// condition checklist and optional notes.
///
/// The photo is the proof both sides rely on later, so pickup cannot be
/// confirmed without one. It is uploaded when the traveller confirms, and
/// the sheet closes with `true` only once the pickup itself is recorded.
class PickupHandoverSheet extends ConsumerStatefulWidget {
  const PickupHandoverSheet({
    required this.delivery,
    super.key,
  });

  final Delivery delivery;

  @override
  ConsumerState<PickupHandoverSheet> createState() =>
      _PickupHandoverSheetState();
}

class _PickupHandoverSheetState extends ConsumerState<PickupHandoverSheet> {
  static const String _uploadFolder = 'pickup-proofs';
  static final RegExp _fileExtension = RegExp(r'\.[A-Za-z0-9]{1,5}$');

  final _formKey = GlobalKey<FormState>();
  final _notesController = TextEditingController();
  PickedImage? _photo;

  /// Where [_photo] was uploaded to. Kept so that trying again after the
  /// pickup itself failed does not upload the same photo twice.
  String? _uploadedUrl;
  String? _errorMessage;
  bool _submitting = false;
  bool _uploading = false;
  bool _inspectedCondition = true;
  bool _noProhibitedItems = true;

  @override
  void initState() {
    super.initState();
    _recoverLostPhoto();
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  /// Shows the photo taken just before Android closed the app to free
  /// memory for its camera, so the traveller does not have to take it again.
  Future<void> _recoverLostPhoto() async {
    final lost =
        await ref.read(imagePickerServiceProvider).retrieveLostImage();
    if (mounted && lost != null && _photo == null) {
      setState(() => _photo = lost);
    }
  }

  void _onPhotoChanged(PickedImage? photo) {
    setState(() {
      _photo = photo;
      _uploadedUrl = null;
      _errorMessage = null;
    });
  }

  String _uploadFileName(PickedImage photo) {
    final extension =
        _fileExtension.firstMatch(photo.fileName)?.group(0) ?? '.jpg';
    final takenAt = DateTime.now().millisecondsSinceEpoch;
    return 'pickup_${widget.delivery.id}_$takenAt$extension';
  }

  /// Uploads [photo], unless it already was, and returns its address.
  Future<String> _ensureUploaded(PickedImage photo) async {
    final existing = _uploadedUrl;
    if (existing != null) return existing;

    setState(() => _uploading = true);
    try {
      final url = await ref.read(storageServiceProvider).uploadImageBytes(
            bytes: photo.bytes,
            fileName: _uploadFileName(photo),
            folder: _uploadFolder,
          );
      _uploadedUrl = url;
      return url;
    } finally {
      if (mounted) {
        setState(() => _uploading = false);
      }
    }
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    final photo = _photo;
    if (photo == null || _submitting) return;
    if (!_formKey.currentState!.validate()) return;
    if (!_inspectedCondition || !_noProhibitedItems) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.verifyConditionChecklistPrompt),
        ),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final String photoUrl;
      try {
        photoUrl = await _ensureUploaded(photo);
      } catch (error) {
        if (mounted) {
          setState(() {
            _errorMessage = error is Failure
                ? error.message
                : l10n.pickupPhotoUploadFailed;
          });
        }
        return;
      }
      if (!mounted) return;

      final success = await ref
          .read(deliveryActionControllerProvider.notifier)
          .confirmPickup(
            deliveryId: widget.delivery.id,
            photoUrl: photoUrl,
            notes: _notesController.text.trim().isEmpty
                ? l10n.defaultPickupInspectedNote
                : _notesController.text.trim(),
          );

      if (!mounted) return;
      if (success) {
        Navigator.of(context).pop(true);
        return;
      }
      final failure = ref.read(deliveryActionControllerProvider).error;
      setState(() {
        _errorMessage =
            failure is Failure ? failure.message : l10n.pickupConfirmFailed;
      });
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Closing the sheet while the photo is on its way would leave the
    // pickup unconfirmed without saying so.
    return PopScope(
      canPop: !_submitting,
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final actionState = ref.watch(deliveryActionControllerProvider);
    final isBusy = _submitting || actionState.isLoading;
    final hasPhoto = _photo != null;

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(
                    l10n.pickupHandoverTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              Text(
                '${widget.delivery.parcelTitle} (${widget.delivery.fromDistrict} → ${widget.delivery.toDistrict})',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),

              // Photo Proof
              Text(
                l10n.pickupPhotoProofLabel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              PhotoPickerField(
                image: _photo,
                enabled: !isBusy,
                emptyHint: l10n.pickupPhotoEmptyHint,
                onChanged: _onPhotoChanged,
                onError: (message) => setState(() => _errorMessage = message),
              ),
              const SizedBox(height: 16),

              // Condition Checkboxes
              CheckboxListTile(
                value: _inspectedCondition,
                onChanged: (v) => setState(() => _inspectedCondition = v ?? false),
                title: Text(l10n.pickupCheckCondition),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
              CheckboxListTile(
                value: _noProhibitedItems,
                onChanged: (v) => setState(() => _noProhibitedItems = v ?? false),
                title: Text(l10n.pickupCheckNoLeaks),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),

              // Notes input
              TextField(
                key: const Key('pickupNotesField'),
                controller: _notesController,
                decoration: InputDecoration(
                  labelText: l10n.pickupNotesHint,
                  border: const OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 20),

              if (_errorMessage != null) ...<Widget>[
                Text(
                  _errorMessage!,
                  key: const Key('pickupErrorText'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Why the button below is disabled
              if (!hasPhoto) ...<Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.info_outline,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        l10n.pickupPhotoRequiredHint,
                        key: const Key('pickupPhotoRequiredHint'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],

              // Confirm Button
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('confirmPickupButton'),
                  onPressed: !hasPhoto || isBusy ? null : _submit,
                  icon: isBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: Text(
                    _uploading
                        ? l10n.pickupPhotoUploading
                        : l10n.confirmPickupAction,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
