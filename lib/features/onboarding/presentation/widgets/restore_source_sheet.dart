import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_typography.dart';

enum RestoreSource { local, googleDrive }

class RestoreSourceSheet extends StatelessWidget {
  const RestoreSourceSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Restore your household',
              style: AppTypography.pageHeader.copyWith(color: context.textPrimary),
            ),
            const SizedBox(height: 16),
            for (final source in RestoreSource.values) ...[
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  side: BorderSide(color: context.borderSubtle),
                ),
                tileColor: context.surfaceContainerLow,
                iconColor: context.brandAccent,
                leading: Icon(source == RestoreSource.local
                    ? Icons.folder_open_outlined
                    : Icons.cloud_download_outlined),
                title: Text(
                  source == RestoreSource.local
                      ? 'Restore from Local Backup'
                      : 'Restore from Google Drive',
                  style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                ),
                subtitle: Text(
                  source == RestoreSource.local
                      ? 'Open a .domora file or import legacy JSON.'
                      : 'Use your Google account and 12-word recovery key.',
                  style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
                ),
                onTap: () => Navigator.pop(context, source),
              ),
              const SizedBox(height: 12),
            ],
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }
}
