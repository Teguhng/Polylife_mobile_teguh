import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../auth/models/user_model.dart';
import '../../auth/providers/auth_provider.dart';
import '../widgets/profile_form_widgets.dart';

class ProfileEditScreen extends ConsumerWidget {
  const ProfileEditScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(userProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Edit profil')),
      body: SafeArea(
        top: false,
        child: user == null
            ? const Center(child: Text('Masuk untuk mengedit profil.'))
            : _ProfileEditForm(
                key: ValueKey(user.id),
                profile: user.profile ?? const UserProfile(),
              ),
      ),
    );
  }
}

class _ProfileEditForm extends ConsumerStatefulWidget {
  const _ProfileEditForm({super.key, required this.profile});

  final UserProfile profile;

  @override
  ConsumerState<_ProfileEditForm> createState() => _ProfileEditFormState();
}

class _ProfileEditFormState extends ConsumerState<_ProfileEditForm> {
  static const _genderOptions = {
    '': 'Tidak diisi',
    'female': 'Perempuan',
    'male': 'Laki-laki',
    'other': 'Lainnya',
    'prefer_not_to_say': 'Pilih untuk tidak menyebutkan',
  };
  static const _themeOptions = {
    'system': 'Ikuti perangkat',
    'light': 'Light',
    'dark': 'Dark',
  };
  static const _languageOptions = {'id': 'Indonesia', 'en': 'English'};
  static const _defaultTimezone = 'Asia/Jakarta';

  final _displayName = TextEditingController();
  final _bio = TextEditingController();
  final _phone = TextEditingController();
  final _dateOfBirth = TextEditingController();
  final _location = TextEditingController();
  final _timezone = TextEditingController(text: _defaultTimezone);
  String _gender = '';
  String _themePreference = 'system';
  String _locale = 'id';
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _syncUntouchedFields(const UserProfile(), widget.profile);
  }

  @override
  void didUpdateWidget(covariant _ProfileEditForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile != widget.profile) {
      _syncUntouchedFields(oldWidget.profile, widget.profile);
    }
  }

  void _syncUntouchedFields(UserProfile previous, UserProfile current) {
    void syncText(
      TextEditingController controller,
      String? oldValue,
      String? newValue, {
      String fallback = '',
    }) {
      final existing = oldValue ?? fallback;
      final next = newValue ?? fallback;
      if (existing != next && controller.text == existing) {
        controller.text = next;
      }
    }

    String syncOption(
      String value,
      String? oldValue,
      String? newValue,
      Map<String, String> options,
    ) {
      final allowed = options.keys.toSet();
      final fallback = options.keys.first;
      return value == profileOptionValue(oldValue, allowed, fallback)
          ? profileOptionValue(newValue, allowed, fallback)
          : value;
    }

    // A refresh from the parent screen can finish while the user is editing.
    syncText(_displayName, previous.displayName, current.displayName);
    syncText(_bio, previous.bio, current.bio);
    syncText(_phone, previous.phone, current.phone);
    syncText(_dateOfBirth, previous.dateOfBirth, current.dateOfBirth);
    syncText(_location, previous.location, current.location);
    syncText(
      _timezone,
      previous.timezone,
      current.timezone,
      fallback: _defaultTimezone,
    );
    _gender = syncOption(
      _gender,
      previous.gender,
      current.gender,
      _genderOptions,
    );
    _themePreference = syncOption(
      _themePreference,
      previous.themePreference,
      current.themePreference,
      _themeOptions,
    );
    _locale = syncOption(
      _locale,
      previous.locale,
      current.locale,
      _languageOptions,
    );
  }

  @override
  void dispose() {
    _displayName.dispose();
    _bio.dispose();
    _phone.dispose();
    _dateOfBirth.dispose();
    _location.dispose();
    _timezone.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    if (_isSaving) return;

    final messenger = ScaffoldMessenger.of(context);
    FocusScope.of(context).unfocus();
    setState(() => _isSaving = true);
    final result = await ref
        .read(authProvider.notifier)
        .updateProfile(
          displayName: _displayName.text,
          bio: _bio.text,
          phone: _phone.text,
          dateOfBirth: _dateOfBirth.text,
          gender: _gender,
          location: _location.text,
          themePreference: _themePreference,
          timezone: _timezone.text,
          locale: _locale,
        );

    if (!mounted) return;
    setState(() => _isSaving = false);
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
    if (result.isSuccess && ModalRoute.of(context)?.isCurrent == true) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);
    final profile = widget.profile;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: palette.cardShadow,
              ),
              child: AbsorbPointer(
                absorbing: _isSaving,
                child: Column(
                  children: [
                    ProfileTextField(
                      label: 'Nama tampilan',
                      controller: _displayName,
                      maxLength: 100,
                    ),
                    ProfileTextField(
                      label: 'Nomor kontak',
                      controller: _phone,
                      maxLength: 30,
                      keyboardType: TextInputType.phone,
                    ),
                    ProfileTextField(
                      label: 'Tanggal lahir',
                      controller: _dateOfBirth,
                      hintText: 'YYYY-MM-DD',
                      keyboardType: TextInputType.datetime,
                    ),
                    ProfileSelectField(
                      key: ValueKey(('gender', profile.gender)),
                      label: 'Gender',
                      value: _gender,
                      onChanged: (value) =>
                          setState(() => _gender = value ?? ''),
                      items: _genderOptions,
                    ),
                    ProfileTextField(
                      label: 'Lokasi',
                      controller: _location,
                      maxLength: 120,
                    ),
                    ProfileSelectField(
                      key: ValueKey(('theme', profile.themePreference)),
                      label: 'Tema profil',
                      value: _themePreference,
                      onChanged: (value) =>
                          setState(() => _themePreference = value ?? 'system'),
                      items: _themeOptions,
                    ),
                    ProfileTextField(
                      label: 'Zona waktu',
                      controller: _timezone,
                      maxLength: 64,
                      hintText: _defaultTimezone,
                    ),
                    ProfileSelectField(
                      key: ValueKey(('locale', profile.locale)),
                      label: 'Bahasa',
                      value: _locale,
                      onChanged: (value) =>
                          setState(() => _locale = value ?? 'id'),
                      items: _languageOptions,
                    ),
                    ProfileTextField(
                      label: 'Bio singkat',
                      controller: _bio,
                      maxLength: 500,
                      maxLines: 4,
                    ),
                    Semantics(
                      container: true,
                      button: true,
                      child: ProfileActionButton(
                        label: _isSaving ? 'Menyimpan...' : 'Simpan profil',
                        isPrimary: true,
                        onTap: _isSaving ? null : _saveProfile,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
