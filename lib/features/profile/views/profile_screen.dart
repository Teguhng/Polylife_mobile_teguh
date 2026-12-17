import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/features/ai/providers/ai_plan_provider.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/ai/widgets/ai_app_bar_action.dart';
import 'package:mobile_ver/features/profile/widgets/profile_avatar.dart';
import 'package:mobile_ver/features/profile/widgets/profile_form_widgets.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _affiliationNameController = TextEditingController();
  final _studentIdNumberController = TextEditingController();
  String _affiliationType = 'university';
  String _studentIdType = 'nim';
  bool _isAvatarBusy = false;
  bool _isRequestingPasswordReset = false;
  bool _isAffiliationEditing = false;
  bool _isAffiliationSaving = false;
  bool _isDeletingAccount = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshProfile(initial: true);
      }
    });
  }

  @override
  void dispose() {
    _affiliationNameController.dispose();
    _studentIdNumberController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(userProvider);
    final palette = ProfilePalette.of(context);

    return Scaffold(
      backgroundColor: palette.background,
      body: SafeArea(
        child: RefreshIndicator(
          color: palette.primary,
          onRefresh: _refreshProfile,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              _TitleBar(
                onBack: () {
                  if (context.canPop()) {
                    context.pop();
                    return;
                  }

                  context.go('/');
                },
                onRefresh: _refreshProfile,
              ),
              const SizedBox(height: 16),
              if (user == null)
                const _EmptySessionCard()
              else ...[
                _ProfileHeaderCard(user: user),
                const SizedBox(height: 14),
                _AvatarActionCard(
                  isBusy: _isAvatarBusy,
                  hasAvatar: user.profile?.hasAvatar == true,
                  onPickAvatar: _pickAvatar,
                  onDeleteAvatar: _deleteAvatar,
                ),
                const SizedBox(height: 14),
                _InfoSection(
                  title: 'Akun',
                  rows: [
                    _InfoRowData(
                      icon: Icons.badge_outlined,
                      label: 'Nama akun',
                      value: user.name,
                    ),
                    _InfoRowData(
                      icon: Icons.mail_outline_rounded,
                      label: 'Email',
                      value: user.email,
                    ),
                    _InfoRowData(
                      icon: Icons.verified_user_outlined,
                      label: 'Status akun',
                      value: _accountStatusLabel(user.accountStatus),
                    ),
                    _InfoRowData(
                      icon: Icons.mark_email_read_outlined,
                      label: 'Verifikasi email',
                      value: user.hasVerifiedEmail
                          ? 'Terverifikasi'
                          : 'Belum terverifikasi',
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _AiSettingsSection(
                  onOpen: () => context.pushNamed('ai-settings'),
                ),
                const SizedBox(height: 14),
                Semantics(
                  container: true,
                  button: true,
                  child: ProfileActionButton(
                    label: 'Edit profil',
                    onTap: () => context.pushNamed('profile-edit'),
                  ),
                ),
                const SizedBox(height: 14),
                _AffiliationSection(
                  user: user,
                  isEditing: _isAffiliationEditing,
                  isSaving: _isAffiliationSaving,
                  affiliationNameController: _affiliationNameController,
                  studentIdNumberController: _studentIdNumberController,
                  affiliationType: _affiliationType,
                  studentIdType: _studentIdType,
                  onTypeChanged: (value) =>
                      setState(() => _affiliationType = value ?? 'university'),
                  onStudentIdTypeChanged: (value) =>
                      setState(() => _studentIdType = value ?? 'nim'),
                  onShowForm: () => _startAffiliationEditing(user),
                  onCancelForm: _stopAffiliationEditing,
                  onSubmit: _submitAffiliationRequest,
                  onCancelPending: _cancelAffiliationRequest,
                ),
                const SizedBox(height: 16),
                _SecuritySection(
                  isRequestingReset: _isRequestingPasswordReset,
                  onRequestReset: _requestPasswordReset,
                ),
                const SizedBox(height: 14),
                _DangerZoneSection(
                  isDeleting: _isDeletingAccount,
                  onDeleteAccount: _confirmDeleteAccount,
                ),
                const SizedBox(height: 14),
                _LogoutButton(onTap: _logout),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _refreshProfile({bool initial = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await ref.read(authProvider.notifier).refreshCurrentUser();
    if (!mounted || initial) return;

    final user = ref.read(userProvider);
    if (user != null) ref.invalidate(aiPlanNameProvider(user.id));
    if (!result.isSuccess) {
      messenger.showSnackBar(SnackBar(content: Text(result.message)));
    }
  }

  Future<void> _logout() async {
    final router = GoRouter.of(context);
    await ref.read(authProvider.notifier).logout();
    if (mounted) {
      router.go('/login');
    }
  }

  Future<void> _pickAvatar() async {
    if (_isAvatarBusy) return;

    final messenger = ScaffoldMessenger.of(context);
    final picker = ImagePicker();
    final image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 256,
      maxHeight: 256,
      imageQuality: 75,
      requestFullMetadata: false,
    );

    if (image == null) return;

    setState(() => _isAvatarBusy = true);
    AuthActionResult result;

    try {
      final avatarBytes = await _prepareAvatarBytesForUpload(image);
      result = await ref
          .read(authProvider.notifier)
          .uploadProfileAvatarBytes(avatarBytes);
    } catch (error) {
      result = AuthActionResult.failure(
        'Foto profil gagal diproses di aplikasi: $error',
      );
    }

    if (!mounted) return;
    setState(() => _isAvatarBusy = false);
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<Uint8List> _prepareAvatarBytesForUpload(XFile image) async {
    final compressed = await _compressAvatarWithNativeCodec(image);
    if (compressed != null) {
      return _normalizeAvatarBytes(compressed);
    }

    return _normalizeAvatarBytes(await image.readAsBytes());
  }

  Uint8List _normalizeAvatarBytes(Uint8List sourceBytes) {
    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null) {
      throw const FormatException('Unsupported avatar image.');
    }

    final oriented = img.bakeOrientation(decoded);
    final squareSize = oriented.width < oriented.height
        ? oriented.width
        : oriented.height;
    final cropped = img.copyCrop(
      oriented,
      x: (oriented.width - squareSize) ~/ 2,
      y: (oriented.height - squareSize) ~/ 2,
      width: squareSize,
      height: squareSize,
    );
    final resized = img.copyResize(
      cropped,
      width: 256,
      height: 256,
      interpolation: img.Interpolation.average,
    );
    final encoded = img.encodeJpg(resized, quality: 82);

    return Uint8List.fromList(encoded);
  }

  Future<Uint8List?> _compressAvatarWithNativeCodec(XFile image) async {
    try {
      final result = await FlutterImageCompress.compressWithFile(
        image.path,
        minWidth: 256,
        minHeight: 256,
        quality: 82,
        format: CompressFormat.jpeg,
        autoCorrectionAngle: true,
        keepExif: false,
      );

      if (result == null) {
        return null;
      }

      if (result.isEmpty) {
        return null;
      }

      return result;
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteAvatar() async {
    if (_isAvatarBusy) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isAvatarBusy = true);
    final result = await ref.read(authProvider.notifier).deleteProfileAvatar();

    if (!mounted) return;
    setState(() => _isAvatarBusy = false);
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  void _startAffiliationEditing(User user) {
    final affiliation = user.affiliation;

    _affiliationType = profileOptionValue(
      affiliation?.type,
      _affiliationTypeOptions.keys.toSet(),
      'university',
    );
    _studentIdType = profileOptionValue(
      affiliation?.studentIdType,
      _identityTypeOptions.keys.toSet(),
      'nim',
    );
    _affiliationNameController.text = affiliation?.name ?? '';
    _studentIdNumberController.text = affiliation?.studentIdNumber ?? '';

    setState(() => _isAffiliationEditing = true);
  }

  void _stopAffiliationEditing() {
    if (_isAffiliationSaving) return;
    setState(() => _isAffiliationEditing = false);
  }

  Future<void> _submitAffiliationRequest() async {
    if (_isAffiliationSaving) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isAffiliationSaving = true);

    final result = await ref
        .read(authProvider.notifier)
        .submitAffiliationRequest(
          affiliationType: _affiliationType,
          affiliationName: _affiliationNameController.text,
          studentIdType: _studentIdType,
          studentIdNumber: _studentIdNumberController.text,
        );

    if (!mounted) return;
    setState(() {
      _isAffiliationSaving = false;
      if (result.isSuccess) {
        _isAffiliationEditing = false;
      }
    });
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<void> _cancelAffiliationRequest() async {
    if (_isAffiliationSaving) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isAffiliationSaving = true);
    final result = await ref
        .read(authProvider.notifier)
        .cancelAffiliationRequest();

    if (!mounted) return;
    setState(() => _isAffiliationSaving = false);
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<void> _requestPasswordReset() async {
    final user = ref.read(userProvider);
    if (_isRequestingPasswordReset || user == null) return;

    setState(() => _isRequestingPasswordReset = true);

    final result = await ref
        .read(authProvider.notifier)
        .requestPasswordReset(user.email);

    if (!mounted) return;
    setState(() => _isRequestingPasswordReset = false);
    if (ref.read(userProvider)?.id != user.id) return;

    final message = result.isSuccess
        ? 'Permintaan diterima. Cek email akunmu untuk link ganti password.'
        : result.message;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmDeleteAccount() async {
    if (_isDeletingAccount) return;

    final passwordController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Hapus akun?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Akun dan data workspace terkait akan dihapus permanen. Masukkan password untuk konfirmasi.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFE25555),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Hapus akun'),
            ),
          ],
        );
      },
    );

    final password = passwordController.text;
    passwordController.dispose();
    if (confirmed != true) return;
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    setState(() => _isDeletingAccount = true);
    final result = await ref
        .read(authProvider.notifier)
        .deleteAccount(password: password);

    if (!mounted) return;
    setState(() => _isDeletingAccount = false);
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
    if (result.isSuccess) {
      router.go('/login');
    }
  }
}

class _TitleBar extends StatelessWidget {
  final VoidCallback onBack;
  final VoidCallback onRefresh;

  const _TitleBar({required this.onBack, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Row(
      children: [
        _CircleActionButton(icon: Icons.arrow_back_rounded, onTap: onBack),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Profil',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: palette.text,
            ),
          ),
        ),
        _CircleActionButton(icon: Icons.refresh_rounded, onTap: onRefresh),
        const SizedBox(width: 4),
        const AiAppBarAction(),
      ],
    );
  }
}

class _AvatarActionCard extends StatelessWidget {
  final bool isBusy;
  final bool hasAvatar;
  final VoidCallback onPickAvatar;
  final VoidCallback onDeleteAvatar;

  const _AvatarActionCard({
    required this.isBusy,
    required this.hasAvatar,
    required this.onPickAvatar,
    required this.onDeleteAvatar,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: palette.cardShadow,
      ),
      child: Row(
        children: [
          Icon(Icons.photo_camera_outlined, color: palette.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              isBusy ? 'Memproses foto...' : 'Foto profil',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: palette.text,
              ),
            ),
          ),
          ProfileActionButton(
            label: 'Pilih',
            onTap: isBusy ? null : onPickAvatar,
          ),
          if (hasAvatar) ...[
            const SizedBox(width: 8),
            ProfileActionButton(
              label: 'Hapus',
              isDanger: true,
              onTap: isBusy ? null : onDeleteAvatar,
            ),
          ],
        ],
      ),
    );
  }
}

class _AffiliationSection extends StatelessWidget {
  final User user;
  final bool isEditing;
  final bool isSaving;
  final TextEditingController affiliationNameController;
  final TextEditingController studentIdNumberController;
  final String affiliationType;
  final String studentIdType;
  final ValueChanged<String?> onTypeChanged;
  final ValueChanged<String?> onStudentIdTypeChanged;
  final VoidCallback onShowForm;
  final VoidCallback onCancelForm;
  final VoidCallback onSubmit;
  final VoidCallback onCancelPending;

  const _AffiliationSection({
    required this.user,
    required this.isEditing,
    required this.isSaving,
    required this.affiliationNameController,
    required this.studentIdNumberController,
    required this.affiliationType,
    required this.studentIdType,
    required this.onTypeChanged,
    required this.onStudentIdTypeChanged,
    required this.onShowForm,
    required this.onCancelForm,
    required this.onSubmit,
    required this.onCancelPending,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);
    final affiliation = user.affiliation;
    final pendingRequest = affiliation?.pendingRequest;
    final hasVerifiedAffiliation =
        affiliation?.status == 'verified' &&
        ((affiliation?.name ?? '').trim().isNotEmpty);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: palette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Kampus dan Identitas',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 12),
          _InfoRow(
            data: _InfoRowData(
              icon: Icons.school_outlined,
              label: 'Afiliasi aktif',
              value:
                  '${_displayValue(affiliation?.name)} · ${_affiliationStatusLabel(affiliation?.status)}',
            ),
          ),
          Divider(height: 1, color: palette.border),
          _InfoRow(
            data: _InfoRowData(
              icon: Icons.confirmation_number_outlined,
              label: _studentIdLabel(affiliation?.studentIdType),
              value: _displayValue(affiliation?.studentIdNumber),
            ),
          ),
          if (pendingRequest != null) ...[
            const SizedBox(height: 12),
            _InlineNotice(
              icon: Icons.hourglass_top_rounded,
              title: 'Pengajuan menunggu review',
              message:
                  '${_affiliationTypeLabel(pendingRequest.type)} - ${_displayValue(pendingRequest.name)}',
              foreground: const Color(0xFFB45309),
              background: const Color(0xFFFFF7E6),
            ),
            const SizedBox(height: 10),
            ProfileActionButton(
              label: isSaving ? 'Membatalkan...' : 'Batalkan pengajuan',
              isDanger: true,
              onTap: isSaving ? null : onCancelPending,
            ),
          ] else if (!isEditing) ...[
            const SizedBox(height: 12),
            ProfileActionButton(
              label: hasVerifiedAffiliation
                  ? 'Ajukan pindah afiliasi'
                  : 'Ajukan afiliasi',
              isPrimary: true,
              onTap: onShowForm,
            ),
          ],
          if (isEditing) ...[
            const SizedBox(height: 14),
            ProfileSelectField(
              label: 'Jenis afiliasi',
              value: affiliationType,
              items: _affiliationTypeOptions,
              onChanged: onTypeChanged,
            ),
            ProfileTextField(
              label: 'Nama afiliasi',
              controller: affiliationNameController,
              maxLength: 160,
            ),
            ProfileSelectField(
              label: 'Tipe identitas',
              value: studentIdType,
              items: _identityTypeOptions,
              onChanged: onStudentIdTypeChanged,
            ),
            ProfileTextField(
              label: 'Nomor identitas',
              controller: studentIdNumberController,
              maxLength: 64,
            ),
            Row(
              children: [
                Expanded(
                  child: ProfileActionButton(
                    label: 'Batal',
                    onTap: isSaving ? null : onCancelForm,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ProfileActionButton(
                    label: isSaving ? 'Mengirim...' : 'Submit',
                    isPrimary: true,
                    onTap: isSaving ? null : onSubmit,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SecuritySection extends StatelessWidget {
  final bool isRequestingReset;
  final VoidCallback onRequestReset;

  const _SecuritySection({
    required this.isRequestingReset,
    required this.onRequestReset,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: palette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Keamanan',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Link untuk membuat password baru akan dikirim ke email akunmu.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: palette.muted,
            ),
          ),
          const SizedBox(height: 14),
          ProfileActionButton(
            label: isRequestingReset
                ? 'Mengirim...'
                : 'Kirim link ganti password',
            isPrimary: true,
            onTap: isRequestingReset ? null : onRequestReset,
          ),
        ],
      ),
    );
  }
}

class _AiSettingsSection extends StatelessWidget {
  const _AiSettingsSection({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: palette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pengaturan AI',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Lihat paket, pemakaian kuota, dan Bank Reset.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: palette.muted,
            ),
          ),
          const SizedBox(height: 14),
          Semantics(
            container: true,
            button: true,
            child: ProfileActionButton(
              label: 'Buka',
              onTap: onOpen,
              isPrimary: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _DangerZoneSection extends StatelessWidget {
  final bool isDeleting;
  final VoidCallback onDeleteAccount;

  const _DangerZoneSection({
    required this.isDeleting,
    required this.onDeleteAccount,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.dangerBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Area Berbahaya',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFE25555),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Hapus akun akan membersihkan sesi dan data lokal akun ini dari perangkat.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: palette.muted,
            ),
          ),
          const SizedBox(height: 12),
          ProfileActionButton(
            label: isDeleting ? 'Menghapus...' : 'Hapus akun',
            isDanger: true,
            onTap: isDeleting ? null : onDeleteAccount,
          ),
        ],
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Color foreground;
  final Color background;

  const _InlineNotice({
    required this.icon,
    required this.title,
    required this.message,
    required this.foreground,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, color: foreground, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileHeaderCard extends ConsumerWidget {
  final User user;

  const _ProfileHeaderCard({required this.user});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ProfilePalette.of(context);
    final planName = ref.watch(aiPlanNameProvider(user.id)).valueOrNull;
    final isDark = context.isDarkMode;
    final badgeForeground = isDark
        ? context.appOnPrimarySoft
        : const Color(0xFF4B3FF2);
    final badgeBackground = isDark
        ? context.appPrimarySoft
        : const Color(0xFFEDEBFF);

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: palette.cardShadow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ProfileAvatar(
            user: user,
            fallbackName: user.displayName,
            size: 64,
            borderWidth: 3,
            gradientColors: const [Color(0xFFE3E8FF), Color(0xFF6C63FF)],
            boxShadow: const [
              BoxShadow(
                color: Color(0x244B3FF2),
                blurRadius: 20,
                offset: Offset(0, 10),
              ),
            ],
            initialsStyle: GoogleFonts.plusJakartaSans(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  user.email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.muted,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _StatusChip(
                      icon: Icons.person_rounded,
                      label: user.roleLabel,
                      foreground: badgeForeground,
                      background: badgeBackground,
                    ),
                    ActionChip(
                      avatar: Icon(
                        Icons.auto_awesome_rounded,
                        size: 14,
                        color: badgeForeground,
                      ),
                      label: Text(
                        planName == null ? 'Paket AI' : 'Paket $planName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      labelStyle: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: badgeForeground,
                      ),
                      shape: const StadiumBorder(),
                      side: isDark
                          ? BorderSide(
                              color: badgeForeground.withValues(alpha: 0.4),
                            )
                          : BorderSide.none,
                      backgroundColor: badgeBackground,
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Buka Pengaturan AI',
                      onPressed: () => context.pushNamed('ai-settings'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoSection extends StatelessWidget {
  final String title;
  final List<_InfoRowData> rows;

  const _InfoSection({required this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: palette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < rows.length; i++) ...[
            _InfoRow(data: rows[i]),
            if (i != rows.length - 1) Divider(height: 1, color: palette.border),
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final _InfoRowData data;

  const _InfoRow({required this.data});

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Container(
            height: 34,
            width: 34,
            decoration: BoxDecoration(
              color: palette.subtle,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(data.icon, size: 18, color: palette.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: palette.muted,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  data.value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color foreground;
  final Color background;

  const _StatusChip({
    required this.icon,
    required this.label,
    required this.foreground,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: foreground),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}

class _LogoutButton extends StatelessWidget {
  final VoidCallback onTap;

  const _LogoutButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.dangerBorder),
          ),
          child: Row(
            children: [
              const Icon(Icons.logout_rounded, color: Color(0xFFE25555)),
              const SizedBox(width: 12),
              Text(
                'Keluar',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFFE25555),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptySessionCard extends StatelessWidget {
  const _EmptySessionCard();

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        'Sesi profil belum tersedia.',
        style: GoogleFonts.plusJakartaSans(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: palette.muted,
        ),
      ),
    );
  }
}

class _CircleActionButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;

  const _CircleActionButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final palette = ProfilePalette.of(context);

    return Material(
      color: palette.surface,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: onTap == null ? 0.5 : 1,
          child: SizedBox(
            height: 42,
            width: 42,
            child: Icon(icon, color: palette.icon, size: 21),
          ),
        ),
      ),
    );
  }
}

class _InfoRowData {
  final IconData icon;
  final String label;
  final String value;

  const _InfoRowData({
    required this.icon,
    required this.label,
    required this.value,
  });
}

const Map<String, String> _affiliationTypeOptions = {
  'school': 'Sekolah',
  'university': 'Universitas',
  'institute': 'Institut',
  'polytechnic': 'Politeknik',
  'academy': 'Akademi',
  'organization': 'Organisasi',
  'company': 'Perusahaan',
  'foundation': 'Yayasan',
  'other': 'Lainnya',
};

const Map<String, String> _identityTypeOptions = {
  'nim': 'NIM',
  'nrp': 'NRP',
  'nisn': 'NISN',
  'nidn': 'NIDN',
  'nip': 'NIP',
  'other': 'Lainnya',
};

String _displayValue(String? value) {
  final text = value?.trim() ?? '';
  return text.isEmpty ? 'Belum diisi' : text;
}

String _accountStatusLabel(String value) {
  switch (value.toLowerCase()) {
    case 'active':
      return 'Aktif';
    case 'banned':
      return 'Diblokir';
    case 'inactive':
      return 'Tidak aktif';
  }

  return _displayValue(value);
}

String _affiliationStatusLabel(String? value) {
  switch ((value ?? '').toLowerCase()) {
    case 'verified':
      return 'Terverifikasi';
    case 'rejected':
      return 'Ditolak';
    case 'pending':
      return 'Menunggu verifikasi';
  }

  return _displayValue(value);
}

String _affiliationTypeLabel(String? value) {
  final normalized = (value ?? '').toLowerCase().trim();
  return _affiliationTypeOptions[normalized] ?? _displayValue(value);
}

String _studentIdLabel(String? value) {
  final normalized = (value ?? '').trim().toUpperCase();
  return normalized.isEmpty ? 'Identitas' : normalized;
}
