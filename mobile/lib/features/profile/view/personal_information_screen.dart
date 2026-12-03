import 'package:flutter/material.dart';

import '../../../core/layout/adaptive_layout.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../models/user.dart';
import '../../../widgets/initials_avatar.dart';
import '../../../widgets/section_card.dart';
import '../state/profile_controller.dart';
import '../state/profile_scope.dart';
import '../state/profile_state.dart';
import 'edit_profile_screen.dart';

/// A read-only view of the caller's personal details.
///
/// Pushed from the Profile tab's "Personal Information" row. Shows name, email,
/// phone, and bio without an editable form — a review, not a form. Editing is
/// one tap away via the "Edit" button in the app bar, which pushes
/// [EditProfileScreen].
///
/// This screen exists so that opening "Personal Information" from the Profile
/// tab does not immediately present an editable form. A form-first flow reads
/// as "something is wrong, fix it" — a review-first flow reads as "here is
/// what we have on file." The distinction is what makes the section a *view*
/// rather than a save button.
class PersonalInformationScreen extends StatefulWidget {
  const PersonalInformationScreen({super.key});

  @override
  State<PersonalInformationScreen> createState() =>
      _PersonalInformationScreenState();
}

class _PersonalInformationScreenState extends State<PersonalInformationScreen> {
  late final ProfileController _controller;

  /// Ensure a fast second tap cannot stack two edit forms.
  bool _openingEdit = false;

  @override
  void initState() {
    super.initState();
    _controller = ProfileScope.readOf(context);
    // Ensure the profile is loaded. If the user reached this screen from the
    // Profile tab, the controller already has the profile cached. If they
    // reached it some other way, load on demand.
    if (_controller.state.user == null) {
      _controller.load();
    }
  }

  Future<void> _openEdit() async {
    if (_openingEdit) {
      return;
    }
    _openingEdit = true;
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (BuildContext context) => const EditProfileScreen(),
          fullscreenDialog: true,
        ),
      );
      // On return, refresh so a save performed in the edit form is reflected
      // here without a manual reload.
      if (mounted) {
        await _controller.refresh();
      }
    } finally {
      _openingEdit = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Personal Information'),
        actions: <Widget>[
          ListenableBuilder(
            listenable: _controller,
            builder: (BuildContext context, Widget? child) {
              return TextButton(
                // Opening the form while the profile is still loading would
                // throw: EditProfileScreen requires a loaded user.
                onPressed: _controller.state.user == null ? null : _openEdit,
                child: const Text('Edit'),
              );
            },
          ),
        ],
      ),
      body: AdaptiveContent(
        maxWidth: ContentWidth.reading,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (BuildContext context, Widget? child) {
            final ProfileState state = _controller.state;

            if (state.user == null) {
              if (state.status == ProfileUiStatus.loading) {
                return const Center(child: CircularProgressIndicator());
              }
              if (state.status == ProfileUiStatus.failed) {
                return _ErrorState(
                  message: state.errorMessage ?? 'Something went wrong.',
                  onRetry: _controller.load,
                );
              }
              return const SizedBox.shrink();
            }

            return _PersonalInformationBody(user: state.user!);
          },
        ),
      ),
    );
  }
}

class _PersonalInformationBody extends StatelessWidget {
  const _PersonalInformationBody({required this.user});

  final User user;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.screenGutter,
          AppSpacing.md,
          AppSpacing.screenGutter,
          MediaQuery.paddingOf(context).bottom + AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _ProfileHeader(user: user),
            const SizedBox(height: AppSpacing.xl),
            SectionCard(
              title: 'Contact details',
              children: <Widget>[
                _InfoRow(
                  icon: Icons.mail_outline,
                  label: 'Email',
                  value: user.email,
                ),
                const Divider(height: 1),
                _InfoRow(
                  icon: Icons.phone_outlined,
                  label: 'Phone',
                  value: user.phone,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SectionCard(
              title: 'About',
              children: <Widget>[
                _InfoRow(
                  icon: Icons.notes_outlined,
                  label: 'Bio',
                  value: user.bio,
                ),
                const Divider(height: 1),
                _InfoRow(
                  icon: Icons.badge_outlined,
                  label: 'Account type',
                  value: _accountType(user),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _accountType(User user) => user.isSeller ? 'Seller' : 'Buyer';

/// The profile picture with the name and account type beneath it.
class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.user});

  final User user;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Column(
      children: <Widget>[
        InitialsAvatar(name: user.name, imageUrl: user.avatarUrl, radius: 48),
        const SizedBox(height: AppSpacing.sm),
        Text(
          user.name,
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          _accountType(user),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.label, this.value});

  final IconData icon;
  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String text = (value ?? '').trim();
    final bool provided = text.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  provided ? text : 'Not provided',
                  style: provided
                      ? theme.textTheme.bodyLarge
                      : theme.textTheme.bodyLarge?.copyWith(
                          color: AppColors.textSecondary,
                          fontStyle: FontStyle.italic,
                        ),
                  softWrap: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.screenGutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: AppSpacing.sm),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: AppSpacing.md),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
