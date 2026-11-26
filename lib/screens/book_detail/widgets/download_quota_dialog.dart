import 'package:flutter/material.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_colors.dart';
import '../../../widgets/app_dialog.dart';

/// 用户自己 Z 站账号当日下载次数用尽时的提醒弹窗。
void showDownloadQuotaDialog(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  showWarningDialog(
    context,
    title: l10n.get('download_quota_title'),
    message: l10n.get('download_quota_desc'),
    okText: 'OK',
    okColor: AppColors.primary,
  );
}
