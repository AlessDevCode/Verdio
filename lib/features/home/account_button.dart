import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import 'settings_sheet.dart';

/// Acceso único y reconocible a la cuenta y los ajustes (avatar con la inicial del correo).
class AccountButton extends ConsumerWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final email = ref.watch(sessionProvider).valueOrNull?.user.email ?? '';
    return IconButton(
      tooltip: email.isEmpty ? 'Mi cuenta y ajustes' : 'Mi cuenta y ajustes ($email)',
      onPressed: () => showSettingsSheet(context),
      icon: CircleAvatar(
        radius: 16,
        backgroundColor: AppColors.mint,
        child: email.isEmpty
            ? const Icon(Icons.person_rounded, size: 18, color: AppColors.primary)
            : Text(email[0].toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primary)),
      ),
    );
  }
}