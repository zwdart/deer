import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/helpers.dart';
import '../../core/i18n.dart';
import '../../services/update/update_platform.dart';
import '../../state/update_view_model.dart';
import '../theme.dart';
import 'dialogs.dart';

Future<void> showUpdateDialog(BuildContext context, UpdateViewModel model) {
  return showDialog<void>(
    context: context,
    builder: (_) => ChangeNotifierProvider<UpdateViewModel>.value(
      value: model,
      child: const _UpdateDialog(),
    ),
  );
}

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog();

  @override
  Widget build(BuildContext context) {
    final model = context.watch<UpdateViewModel>();
    final screen = MediaQuery.sizeOf(context);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: screen.height * 0.86,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, model),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 16),
                child: _body(context, model),
              ),
            ),
            _footer(context, model),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    final status = model.status;
    final color = status == UpdateStatus.error ? colors.danger : colors.accent;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_statusIcon(status), color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _statusTitle(model),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                ..._subtitle(context, model),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.close, size: 18, color: colors.muted),
            visualDensity: VisualDensity.compact,
            tooltip: L10n.instance.tr('system.close'),
          ),
        ],
      ),
    );
  }

  List<Widget> _subtitle(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    final text = switch (model.status) {
      UpdateStatus.upToDate => trf('ui.current_version__arg_0', [
        model.localVersion,
      ]),
      UpdateStatus.available => _versionFlow(model),
      UpdateStatus.downloading =>
        model.total > 0 ? '${(model.progress * 100).round()}%' : '',
      UpdateStatus.downloaded =>
        model.downloadedFile == null
            ? ''
            : model.downloadedFile!.path.split(RegExp(r'[\\/]')).last,
      UpdateStatus.error => (model.error ?? '').trim(),
      _ => '',
    };
    if (text.isEmpty) return const [];
    return [
      const SizedBox(height: 3),
      Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: colors.muted, height: 1.35),
      ),
    ];
  }

  Widget _body(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 6),
          child: Text(
            trf('update.source_current', [model.sourceLabel]),
            style: TextStyle(fontSize: 11.5, color: colors.faint),
          ),
        ),
        _bodyContent(context, model),
      ],
    );
  }

  Widget _bodyContent(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    switch (model.status) {
      case UpdateStatus.idle:
        return _hint(
          context,
          L10n.instance.tr(
            'update.check_for_updates_to_fetch_the_latest_release_information_from_the_server',
          ),
        );
      case UpdateStatus.checking:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 22),
          child: Center(
            child: Column(
              children: [
                SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  L10n.instance.tr('update.checking_for_updates'),
                  style: TextStyle(fontSize: 12.5, color: colors.muted),
                ),
              ],
            ),
          ),
        );
      case UpdateStatus.upToDate:
        return _hint(
          context,
          trf('ui.current_version__arg_0', [model.localVersion]),
        );
      case UpdateStatus.noAsset:
        return _hint(
          context,
          L10n.instance.tr(
            'update.no_package_is_available_for_this_platform_download_it_manually_from_the_release_page',
          ),
        );
      case UpdateStatus.available:
        return _available(context, model);
      case UpdateStatus.downloading:
        return _downloading(context, model);
      case UpdateStatus.downloaded:
        return _downloaded(context, model);
      case UpdateStatus.error:
        return _hint(
          context,
          L10n.instance.tr(model.error ?? 'ui.please_try_again_later'),
        );
    }
  }

  Widget _available(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    final result = model.result!;
    final release = result.release;
    final asset = result.asset;

    final info = <Widget>[
      _infoRow(
        context,
        L10n.instance.tr('ui.current_version_2'),
        result.localVersion.toString(),
      ),
      _infoRow(
        context,
        L10n.instance.tr('update.latest_version'),
        result.remoteVersion.toString(),
      ),
      if (release.publishedAt != null)
        _infoRow(
          context,
          L10n.instance.tr('ui.release_date'),
          _formatDate(release.publishedAt!),
        ),
      _infoRow(
        context,
        L10n.instance.tr('ui.platform'),
        _platformLabel(result.platform),
      ),
      if (asset != null) ...[
        _infoRow(context, L10n.instance.tr('update.package'), asset.name),
        if (asset.hasSize)
          _infoRow(
            context,
            L10n.instance.tr('update.package_size'),
            humanSize(asset.size),
          ),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colors.panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: info,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          L10n.instance.tr('update.release_notes'),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: colors.muted,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxHeight: 180),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              release.notes.trim().isEmpty
                  ? L10n.instance.tr('update.no_release_notes')
                  : release.notes.trim(),
              style: TextStyle(fontSize: 12.5, height: 1.5, color: colors.text),
            ),
          ),
        ),
      ],
    );
  }

  Widget _downloading(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    final known = model.total > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                humanSize(model.received),
                style: TextStyle(fontSize: 12.5, color: colors.muted),
              ),
              if (known)
                Text(
                  '${(model.progress * 100).round()}%',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: known ? model.progress : null,
              minHeight: 7,
              color: colors.accent,
              backgroundColor: colors.border,
            ),
          ),
          if (known) ...[
            const SizedBox(height: 8),
            Text(
              humanSize(model.total),
              style: TextStyle(fontSize: 11.5, color: colors.muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _downloaded(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          L10n.instance.tr('update.package_saved'),
          style: TextStyle(fontSize: 13, height: 1.5, color: colors.muted),
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: SelectableText(
            model.downloadedFile?.path ?? '',
            style: TextStyle(fontSize: 11.5, height: 1.4, color: colors.muted),
          ),
        ),
      ],
    );
  }

  Widget _hint(BuildContext context, String text) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 13, height: 1.5, color: colors.muted),
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(fontSize: 12.5, color: colors.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    final platform = model.result?.platform ?? model.platform;
    Widget? primary;
    final secondary = <Widget>[];

    switch (model.status) {
      case UpdateStatus.idle:
        primary = _primary(
          L10n.instance.tr('update.check_for_updates'),
          model.check,
        );
      case UpdateStatus.checking:
        secondary.add(
          _plain(L10n.instance.tr('system.hide'), () => Navigator.pop(context)),
        );
      case UpdateStatus.upToDate:
        primary = _primary(
          L10n.instance.tr('ui.check_again'),
          () => model.check(localVersion: model.localVersion),
        );
      case UpdateStatus.noAsset:
        primary = _primary(
          L10n.instance.tr('ui.open_in_browser'),
          () => _openBrowser(context, model),
        );
        secondary.add(
          _plain(
            L10n.instance.tr('system.close'),
            () => Navigator.pop(context),
          ),
        );
      case UpdateStatus.available:
        primary = _primary(_downloadLabel(platform), model.download);
        secondary.add(
          _plain(L10n.instance.tr('ui.later'), () => Navigator.pop(context)),
        );
        secondary.add(_more(context, model));
      case UpdateStatus.downloading:
        secondary.add(
          _plain(L10n.instance.tr('system.hide'), () => Navigator.pop(context)),
        );
      case UpdateStatus.downloaded:
        primary = _primary(
          _openLabel(platform),
          () => _openDownloaded(context, model),
        );
        // Linux 的 share_plus 不支持分享文件，直接不显示，改用「在文件夹中显示」。
        if (platform != UpdatePlatform.linux) {
          secondary.add(
            _plain(
              L10n.instance.tr('share.share_package'),
              () => _shareDownloaded(context, model),
            ),
          );
        }
        secondary.add(_more(context, model));
      case UpdateStatus.error:
        final retryDownload = model.result?.asset != null;
        primary = _primary(
          L10n.instance.tr(
            retryDownload ? 'ui.retry_download' : 'ui.check_again',
          ),
          retryDownload
              ? model.download
              : () => model.check(localVersion: model.localVersion),
        );
        secondary.add(
          _plain(
            L10n.instance.tr('system.close'),
            () => Navigator.pop(context),
          ),
        );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?primary,
          if (secondary.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: primary != null ? 4 : 0),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 4,
                runSpacing: 2,
                children: secondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _primary(String label, VoidCallback onPressed) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(onPressed: onPressed, child: Text(label)),
    );
  }

  Widget _plain(String label, VoidCallback onPressed) {
    return TextButton(onPressed: onPressed, child: Text(label));
  }

  Widget _more(BuildContext context, UpdateViewModel model) {
    final colors = appColors(context);
    final platform = model.result?.platform ?? model.platform;
    final desktop =
        platform == UpdatePlatform.macOS ||
        platform == UpdatePlatform.windows ||
        platform == UpdatePlatform.linux;
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_horiz, size: 20, color: colors.muted),
      tooltip: L10n.instance.tr('ui.more'),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 140),
      itemBuilder: (_) => [
        if (desktop && model.status == UpdateStatus.downloaded)
          PopupMenuItem(
            value: 'reveal',
            child: Text(L10n.instance.tr('ui.show_in_folder')),
          ),
        PopupMenuItem(
          value: 'link',
          child: Text(L10n.instance.tr('ui.copy_link')),
        ),
        PopupMenuItem(
          value: 'browser',
          child: Text(L10n.instance.tr('ui.open_in_browser')),
        ),
      ],
      onSelected: (value) async {
        if (value == 'reveal') {
          final error = await model.revealDownloaded();
          if (context.mounted && error != null) {
            showAppSnack(context, L10n.instance.tr(error));
          }
          return;
        }
        if (value == 'link') {
          final ok = await model.copyLink();
          if (context.mounted) {
            showAppSnack(
              context,
              L10n.instance.tr(
                ok
                    ? 'ui.download_link_copied'
                    : 'ui.no_download_link_available',
              ),
            );
          }
          return;
        }
        await _openBrowser(context, model);
      },
    );
  }

  Future<void> _openDownloaded(
    BuildContext context,
    UpdateViewModel model,
  ) async {
    final platform = model.result?.platform ?? model.platform;
    final desktop =
        platform == UpdatePlatform.windows ||
        platform == UpdatePlatform.macOS ||
        platform == UpdatePlatform.linux;
    if (desktop && model.quitForInstall != null) {
      final ok = await confirmAction(
        context,
        title: L10n.instance.tr('update.quit_before_install_title'),
        message: L10n.instance.tr('update.quit_before_install_message'),
        confirm: L10n.instance.tr('update.quit_before_install_confirm'),
      );
      if (!ok || !context.mounted) return;
    }
    final error = await model.openDownloaded();
    if (!context.mounted) return;
    if (error != null) {
      showAppSnack(context, L10n.instance.tr(error));
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _shareDownloaded(
    BuildContext context,
    UpdateViewModel model,
  ) async {
    final error = await model.shareDownloaded();
    if (!context.mounted) return;
    if (error == null) return;
    if (error == 'update.share_unsupported') {
      // 老系统 / 平台不支持分享文件 → 退回「在文件夹中显示」，至少能拿到路径。
      final fallback = await model.revealDownloaded();
      if (!context.mounted) return;
      showAppSnack(
        context,
        L10n.instance.tr(
          fallback == null
              ? 'update.share_unsupported'
              : 'ui.could_not_open_download_folder',
        ),
      );
      return;
    }
    showAppSnack(context, L10n.instance.tr(error));
  }

  Future<void> _openBrowser(BuildContext context, UpdateViewModel model) async {
    final error = await model.openInBrowser();
    if (context.mounted && error != null) {
      showAppSnack(context, L10n.instance.tr(error));
    }
  }

  static IconData _statusIcon(UpdateStatus status) {
    return switch (status) {
      UpdateStatus.idle || UpdateStatus.checking => Icons.system_update_alt,
      UpdateStatus.upToDate => Icons.check_circle_outline,
      UpdateStatus.noAsset => Icons.info_outline,
      UpdateStatus.available => Icons.new_releases_outlined,
      UpdateStatus.downloading => Icons.download_outlined,
      UpdateStatus.downloaded => Icons.download_done_outlined,
      UpdateStatus.error => Icons.error_outline,
    };
  }

  static String _statusTitle(UpdateViewModel model) {
    return switch (model.status) {
      UpdateStatus.idle => L10n.instance.tr('update.version_update'),
      UpdateStatus.checking => L10n.instance.tr('update.checking_for_updates'),
      UpdateStatus.upToDate => L10n.instance.tr("update.you're_up_to_date"),
      UpdateStatus.noAsset || UpdateStatus.available => L10n.instance.tr(
        'update.new_version_available',
      ),
      UpdateStatus.downloading => L10n.instance.tr(
        'update.downloading_package',
      ),
      UpdateStatus.downloaded => L10n.instance.tr('ui.download_complete'),
      UpdateStatus.error => L10n.instance.tr('update.update_check_failed'),
    };
  }

  static String _versionFlow(UpdateViewModel model) {
    final result = model.result;
    if (result == null) return '';
    final local = result.localVersion.toString();
    final remote = result.remoteVersion.toString();
    return local == remote ? remote : '$local → $remote';
  }

  static String _downloadLabel(UpdatePlatform platform) {
    return switch (platform) {
      UpdatePlatform.android => L10n.instance.tr('ui.download_apk'),
      UpdatePlatform.ios => L10n.instance.tr('share.download_share'),
      UpdatePlatform.macOS ||
      UpdatePlatform.windows ||
      UpdatePlatform.linux => L10n.instance.tr('update.download_package'),
    };
  }

  static String _openLabel(UpdatePlatform platform) {
    return switch (platform) {
      UpdatePlatform.ios => L10n.instance.tr('share.share_package'),
      UpdatePlatform.android => L10n.instance.tr('update.open_package'),
      UpdatePlatform.macOS ||
      UpdatePlatform.windows ||
      UpdatePlatform.linux => L10n.instance.tr('update.open_package'),
    };
  }

  static String _platformLabel(UpdatePlatform platform) {
    return switch (platform) {
      UpdatePlatform.android => 'Android',
      UpdatePlatform.ios => 'iOS',
      UpdatePlatform.macOS => 'macOS',
      UpdatePlatform.windows => 'Windows',
      UpdatePlatform.linux => 'Linux',
    };
  }

  static String _formatDate(DateTime value) {
    final date = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }
}
