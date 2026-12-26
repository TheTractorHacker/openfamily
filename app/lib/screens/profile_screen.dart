import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/user_profile.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../models/security_models.dart' show AccountInfo;
import '../services/error_copy.dart';
import '../services/security_api.dart';
import 'change_password_screen.dart';
import 'security_widgets.dart' show errorText;

/// The authenticated user's account profile and private profile photo.
///
/// Photos are selected from the device gallery, resized before reading when the
/// platform supports it, and uploaded as raw authenticated bytes. This screen
/// intentionally does not use a public avatar URL or persist a local file path.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.securityApi = const ApiSecurityApi()});

  /// Behind "Change password".
  final SecurityApi securityApi;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const double _pickerMaxDimension = 1600;

  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();

  UserProfile? _profile;
  Uint8List? _avatarBytes;
  Uint8List? _pendingAvatarBytes;
  bool _loading = true;
  bool _avatarSaving = false;
  bool _nameSaving = false;
  bool _nameDirty = false;
  int _profileLoadGeneration = 0;
  String? _error;
  String? _avatarError;
  String? _nameError;
  bool _openingPassword = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  /// The change-password page asks for a code when two-factor is on, so find that out first.
  Future<void> _changePassword() async {
    if (_openingPassword) return;
    setState(() => _openingPassword = true);
    try {
      final AccountInfo account = await widget.securityApi.getAccount();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<Object?>(
          builder: (_) => ChangePasswordScreen(totpEnabled: account.totpEnabled, api: widget.securityApi),
        ),
      );
    } on SessionExpiredException {
      // ApiClient has already started the root redirect to login.
      return;
    } catch (error) {
      if (mounted) _showSnackBar(errorText(error));
    } finally {
      if (mounted) setState(() => _openingPassword = false);
    }
  }

  Future<void> _loadProfile() async {
    // Avoid a pull-to-refresh racing an in-flight save and replacing a local
    // preview or name edit with a stale server response.
    if (_avatarSaving || _nameSaving) return;

    final int generation = ++_profileLoadGeneration;

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _avatarError = null;
      });
    }

    try {
      final UserProfile profile = await ApiClient.getProfile();
      if (!mounted || generation != _profileLoadGeneration) return;
      Uint8List? avatarBytes;
      String? avatarError;

      if (profile.hasAvatar) {
        try {
          avatarBytes = await ApiClient.getProfileAvatar();
        } on SessionExpiredException {
          // ApiClient has already started the root redirect to login.
          rethrow;
        } on ApiException catch (error) {
          // A profile can still be useful if just its image is temporarily
          // unavailable. Keep identity details on screen and offer retry.
          avatarError = error.message;
        } catch (_) {
          avatarError = 'Couldn\'t load your profile photo. Please try again.';
        }
      }

      if (!mounted || generation != _profileLoadGeneration) return;
      setState(() {
        // A 404 means the profile metadata was stale, but a transient image
        // request failure should not hide the available Change/Remove actions.
        _profile = profile.copyWith(
          hasAvatar:
              avatarError == null ? avatarBytes != null : profile.hasAvatar,
        );
        if (!_nameDirty) {
          _nameController.value = TextEditingValue(
            text: profile.name,
            selection: TextSelection.collapsed(offset: profile.name.length),
          );
          final String phone = profile.phone ?? '';
          _phoneController.value = TextEditingValue(
            text: phone,
            selection: TextSelection.collapsed(offset: phone.length),
          );
        }
        _avatarBytes = avatarBytes;
        _loading = false;
        _avatarError = avatarError;
      });
    } on SessionExpiredException {
      // ApiClient has already started the root redirect to login.
      return;
    } on ApiException catch (error) {
      if (!mounted || generation != _profileLoadGeneration) return;
      setState(() {
        _loading = false;
        _error = error.status == 0 ? describeError(error).message : error.message;
      });
    } catch (_) {
      if (!mounted || generation != _profileLoadGeneration) return;
      setState(() {
        _loading = false;
        _error = 'Couldn\'t load your profile. Please try again.';
      });
    }
  }

  Future<void> _saveName() async {
    if (_avatarSaving || _nameSaving) return;

    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Name is required.');
      return;
    }

    setState(() {
      // An older profile GET must not overwrite this new name when it finishes.
      _profileLoadGeneration++;
      _nameSaving = true;
      _nameError = null;
    });

    try {
      final dynamic response = await ApiClient.patch(
        '/me',
        body: <String, dynamic>{
          'name': name,
          'phone': _phoneController.text.trim(),
        },
      );
      final Map<String, dynamic> updated = response as Map<String, dynamic>;
      final String savedName = updated['name'] as String? ?? name;
      final String? savedPhone = updated['phone'] as String?;
      if (!mounted) return;
      setState(() {
        _profile = _profile?.copyWith(
          name: savedName,
          phone: savedPhone,
          clearPhone: savedPhone == null,
        );
        _nameController.value = TextEditingValue(
          text: savedName,
          selection: TextSelection.collapsed(offset: savedName.length),
        );
        final String phoneText = savedPhone ?? '';
        _phoneController.value = TextEditingValue(
          text: phoneText,
          selection: TextSelection.collapsed(offset: phoneText.length),
        );
        _nameDirty = false;
        _nameSaving = false;
      });
      _showSnackBar('Profile updated.');
    } on SessionExpiredException {
      // ApiClient has already started the root redirect to login.
      return;
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _nameSaving = false;
        _nameError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _nameSaving = false;
        _nameError = 'Couldn\'t update your profile. Please try again.';
      });
    }
  }

  Future<void> _chooseAndUploadAvatar() async {
    if (_loading || _avatarSaving || _nameSaving) return;

    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: _pickerMaxDimension,
        maxHeight: _pickerMaxDimension,
        // Smaller, appropriately sized uploads are friendlier to both a
        // mobile connection and the 5 MiB API limit. PNGs may remain large,
        // so their byte size is always checked below.
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (image == null) return;

      // Reject a large picker result before reading it fully into memory. The
      // byte check below remains necessary because this is still an external
      // platform result.
      final int length = await image.length();
      if (!mounted) return;
      if (length <= 0 || length > ApiClient.maxProfileAvatarBytes) {
        _setAvatarError('Profile photos must be 5 MB or smaller.');
        return;
      }

      final Uint8List bytes = await image.readAsBytes();
      if (!mounted) return;

      final String? contentType = _avatarContentType(bytes);
      if (contentType == null) {
        _setAvatarError('Choose a JPEG or PNG image.');
        return;
      }
      if (bytes.isEmpty || bytes.length > ApiClient.maxProfileAvatarBytes) {
        _setAvatarError('Profile photos must be 5 MB or smaller.');
        return;
      }

      // Show a local byte preview as soon as the selection is valid, while the
      // upload is in progress. If uploading fails it is rolled back below.
      setState(() {
        // Any older refresh must not overwrite the selected-image preview.
        _profileLoadGeneration++;
        _pendingAvatarBytes = bytes;
        _avatarSaving = true;
        _avatarError = null;
      });

      await ApiClient.uploadProfileAvatar(
        bytes: bytes,
        contentType: contentType,
      );
      if (!mounted) return;
      setState(() {
        _avatarBytes = bytes;
        _pendingAvatarBytes = null;
        _avatarSaving = false;
        _profile = _profile?.copyWith(
          hasAvatar: true,
          avatarUpdatedAt: DateTime.now().toUtc(),
        );
      });
      _showSnackBar('Profile photo updated.');
    } on SessionExpiredException {
      // ApiClient has already started the root redirect to login.
      return;
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _pendingAvatarBytes = null;
        _avatarSaving = false;
        _avatarError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _pendingAvatarBytes = null;
        _avatarSaving = false;
        _avatarError = 'Couldn\'t update your profile photo. Please try again.';
      });
    }
  }

  Future<void> _removeAvatar() async {
    if (_avatarSaving || _nameSaving || _profile?.hasAvatar != true) return;

    final bool confirmed = await showDsConfirm(
      context,
      title: 'Remove profile photo?',
      message:
          'Your photo will be removed from this device view and your server.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      // Any older refresh must not reintroduce the avatar while deletion is
      // in progress.
      _profileLoadGeneration++;
      _avatarSaving = true;
      _avatarError = null;
    });
    try {
      await ApiClient.deleteProfileAvatar();
      if (!mounted) return;
      setState(() {
        _avatarBytes = null;
        _pendingAvatarBytes = null;
        _avatarSaving = false;
        _profile = _profile?.copyWith(
          hasAvatar: false,
          clearAvatarUpdatedAt: true,
        );
      });
      _showSnackBar('Profile photo removed.');
    } on SessionExpiredException {
      // ApiClient has already started the root redirect to login.
      return;
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _avatarSaving = false;
        _avatarError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _avatarSaving = false;
        _avatarError = 'Couldn\'t remove your profile photo. Please try again.';
      });
    }
  }

  void _setAvatarError(String message) {
    if (!mounted) return;
    setState(() => _avatarError = message);
  }

  void _onNameChanged(String _) {
    if (_nameDirty && _nameError == null) return;
    setState(() {
      _nameDirty = true;
      _nameError = null;
    });
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Identifies only the two API-supported formats from their bytes. A file
  /// extension or picker MIME label can be misleading, so neither is trusted.
  static String? _avatarContentType(Uint8List bytes) {
    final bool jpeg = bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff;
    if (jpeg) return 'image/jpeg';

    final bool png = bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0d &&
        bytes[5] == 0x0a &&
        bytes[6] == 0x1a &&
        bytes[7] == 0x0a;
    return png ? 'image/png' : null;
  }

  @override
  Widget build(BuildContext context) {
    final UserProfile? profile = _profile;
    if (_loading || profile == null) {
      return DsScreen(
        title: 'Profile',
        backSize: 46,
        body: _loading
            ? const DsSkeletonList(rows: 4, avatar: true)
            : _ProfileLoadError(message: _error, onRetry: _loadProfile),
      );
    }
    final bool locked = _nameSaving || _avatarSaving;
    return DsScreen(
      title: 'Profile',
      backSize: 46,
      onRefresh: _loadProfile,
      children: <Widget>[
        _AvatarEditor(
          name: profile.name,
          avatarBytes: _pendingAvatarBytes ?? _avatarBytes,
          saving: _avatarSaving,
        ),
        // The two photo buttons are raised controls on the page.
        DsSurface(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            children: <Widget>[
              DsPillButton.small(
                padding: 17,
                onPressed: locked ? null : _chooseAndUploadAvatar,
                label: !profile.hasAvatar ? 'Add photo' : 'Change photo',
              ),
              if (profile.hasAvatar)
                DsPillButton.small(
                  padding: 17,
                  style: DsPillStyle.dangerOutline,
                  onPressed: locked ? null : _removeAvatar,
                  label: 'Remove photo',
                ),
            ],
          ),
        ),
        if (_avatarError != null)
          _AvatarError(message: _avatarError!, onRetry: _loadProfile),
        const DsFootnote(
          'Your photo is stored privately on your Orbitly server and shared only with authenticated family members '
          'and platform administrators.',
          center: true,
        ),
        const DsSectionHeader('About you'),
        DsTextField(
          inset: 0,
          label: 'Name',
          controller: _nameController,
          enabled: !locked,
          textCapitalization: TextCapitalization.words,
          onChanged: _onNameChanged,
        ),
        DsTextField(
          inset: 0,
          label: 'Phone (SMS alerts)',
          hint: '+15551234567',
          controller: _phoneController,
          enabled: !locked,
          keyboardType: TextInputType.phone,
          onChanged: _onNameChanged,
        ),
        if (_nameError != null) DsMessage(_nameError!, topGap: 0),
        DsBusyButton(
          label: 'Save changes',
          height: 56,
          busy: _nameSaving,
          onPressed: locked ? null : _saveName,
        ),
        const DsSectionHeader('Account'),
        DsRowGroup(
          children: <Widget>[
            DsListRow(
              title: profile.email,
              subtitle: 'Email',
              semanticLabel: 'Email: ${profile.email}',
            ),
            DsListRow(
              title: _roleLabel(profile.role),
              subtitle: 'Role',
              semanticLabel: 'Role: ${_roleLabel(profile.role)}',
            ),
            DsListRow(
              title: 'Change password',
              subtitle: 'Signs out your other devices',
              trailing: _openingPassword
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : null,
              chevron: !_openingPassword,
              onTap: _changePassword,
            ),
          ],
        ),
      ],
    );
  }

  static String _roleLabel(String role) {
    if (role.isEmpty) return 'Member';
    return role
        .split(RegExp(r'\s+|_|-'))
        .where((String word) => word.isNotEmpty)
        .map((String word) => '${word[0].toUpperCase()}${word.substring(1)}')
        .join(' ');
  }
}

class _AvatarEditor extends StatelessWidget {
  const _AvatarEditor({
    required this.name,
    required this.avatarBytes,
    required this.saving,
  });

  final String name;
  final Uint8List? avatarBytes;
  final bool saving;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String initials = _initials(name);
    final String semanticLabel = avatarBytes == null
        ? 'No profile photo. Initials $initials.'
        : 'Profile photo for $name.';
    final Widget letters = Center(
      child: Text(
        initials,
        // The circle does not grow with the text, so neither do its letters.
        textScaler: TextScaler.noScaling,
        style: AppType.pageTitle.copyWith(fontSize: 38, height: 1, color: c.onAccent),
      ),
    );
    return Center(
      child: Semantics(
        image: true,
        label: saving ? '$semanticLabel Uploading.' : semanticLabel,
        excludeSemantics: true,
        child: Container(
          width: 104,
          height: 104,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(shape: BoxShape.circle, color: c.accent),
          foregroundDecoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c.text, width: 3),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (avatarBytes == null)
                letters
              else
                Image.memory(avatarBytes!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => letters),
              if (saving)
                ColoredBox(
                  color: Colors.black.withValues(alpha: 0.35),
                  child: const Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _initials(String name) {
    final List<String> parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }
}

class _AvatarError extends StatelessWidget {
  const _AvatarError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DsMessage(message, topGap: 0),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: DsPillButton.text(label: 'Retry', onPressed: onRetry),
        ),
      ],
    );
  }
}

class _ProfileLoadError extends StatelessWidget {
  const _ProfileLoadError({required this.message, required this.onRetry});

  final String? message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return DsErrorState(
      title: 'Couldn\'t load your profile',
      message: message ?? 'Please try again.',
      onRetry: onRetry,
    );
  }
}
