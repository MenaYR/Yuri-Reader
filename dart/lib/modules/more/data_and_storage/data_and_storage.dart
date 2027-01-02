import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yuri_reader/modules/more/data_and_storage/mangayomi_import.dart';
import 'package:yuri_reader/modules/more/data_and_storage/providers/auto_backup.dart';
import 'package:yuri_reader/modules/more/data_and_storage/providers/backup_compression.dart';
import 'package:yuri_reader/modules/more/data_and_storage/providers/backup_encryption.dart';
import 'package:yuri_reader/modules/more/data_and_storage/providers/storage_usage.dart';
import 'package:yuri_reader/modules/more/data_and_storage/widgets/backup_encryption_password_dialog.dart';
import 'package:yuri_reader/modules/more/data_and_storage/widgets/data_maintenance_tiles.dart';
import 'package:yuri_reader/modules/more/data_and_storage/widgets/rollback_last_change_tile.dart';
import 'package:yuri_reader/modules/more/data_and_storage/widgets/source_management_tiles.dart';
import 'package:yuri_reader/modules/more/data_and_storage/widgets/unified_restore.dart';
import 'package:mangayomi_core/modules/more/settings/downloads/providers/downloads_state_provider.dart';
import 'package:mangayomi_core/providers/backup_preferences_providers.dart';
import 'package:mangayomi_core/providers/l10n_providers.dart';
import 'package:mangayomi_core/services/backup_password_storage.dart';
import 'package:mangayomi_core/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi_core/utils/file_picker_directory.dart';
import 'package:yuri_reader/modules/widgets/tv_escapable_slider.dart';
import 'package:mangayomi_core/providers/storage_provider.dart';
import 'package:yuri_reader/utils/app_restart.dart';
import 'package:mangayomi_core/utils/platform_utils.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

class DataAndStorage extends ConsumerWidget {
  const DataAndStorage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backupFrequency = ref.watch(backupFrequencyStateProvider);
    final autoBackupRetention = ref.watch(autoBackupRetentionProvider);
    final autoBackupLocation = ref.watch(autoBackupLocationStateProvider);
    final downloadLocationState = ref.watch(downloadLocationStateProvider);
    final totalChapterCacheSize = ref.watch(totalChapterCacheSizeStateProvider);
    final clearChapterCacheOnAppLaunch = ref.watch(
      clearChapterCacheOnAppLaunchStateProvider,
    );
    final l10n = l10nLocalizations(context)!;
    final compression = ref.watch(backupCompressionLevelProvider);
    final backupEncryptionEnabled = ref.watch(backupEncryptionEnabledProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.data_and_storage)),
      body: SingleChildScrollView(
        padding: pageInsets(context),
        child: Column(
          children: [
            ListTile(
              onTap: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    return AlertDialog(
                      title: Text(l10n.download_location),
                      content: SizedBox(
                        width: context.width(0.8),
                        child: RadioGroup(
                          groupValue: downloadLocationState.$2.isEmpty
                              ? downloadLocationState.$1
                              : downloadLocationState.$2,
                          onChanged: (value) async {
                            if (value == downloadLocationState.$1) {
                              ref
                                  .read(downloadLocationStateProvider.notifier)
                                  .set("");
                              Navigator.pop(context);
                            } else {
                              String? result =
                                  await pickDirectoryPath(
                                    linuxOptions: const LinuxOptions(
                                      lockParentWindow: true,
                                    ),
                                  );

                              if (result != null) {
                                ref
                                    .read(
                                      downloadLocationStateProvider.notifier,
                                    )
                                    .set(result);
                              } else {}
                              if (!context.mounted) return;
                              Navigator.pop(context);
                            }
                          },
                          child: SuperListView(
                            shrinkWrap: true,
                            children: [
                              RadioListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.all(0),
                                value: downloadLocationState.$1,
                                title: Text(downloadLocationState.$1),
                              ),
                              RadioListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.all(0),
                                value: downloadLocationState.$2,
                                title: Text(l10n.custom_location),
                              ),
                            ],
                          ),
                        ),
                      ),
                      actions: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () async {
                                Navigator.pop(context);
                              },
                              child: Text(
                                l10n.cancel,
                                style: TextStyle(color: context.primaryColor),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                );
              },
              title: Text(
                '${l10n.download_location} (${l10n.this_device_only})',
              ),
              subtitle: Text(
                downloadLocationState.$2.isEmpty
                    ? downloadLocationState.$1
                    : downloadLocationState.$2,
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            ListTile(
              title: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: context.secondaryColor,
                    ),
                  ],
                ),
              ),
              subtitle: Text(
                l10n.download_location_info,
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
              child: Row(
                children: [
                  Text(
                    l10n.backup_and_restore,
                    style: TextStyle(fontSize: 13, color: context.primaryColor),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15),
              child: Row(
                children: [
                  Expanded(
                    child: SegmentedButton(
                      emptySelectionAllowed: true,
                      showSelectedIcon: false,
                      style: TextButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(50),
                        ),
                      ),
                      segments: [
                        ButtonSegment(
                          value: 'create',
                          label: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(l10n.create_backup),
                          ),
                        ),
                        ButtonSegment(
                          value: 'restore',
                          label: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(l10n.restore_backup),
                          ),
                        ),
                      ],
                      selected: {},
                      onSelectionChanged: (newSelection) {
                        if (newSelection.contains('create')) {
                          context.push('/createBackup');
                        } else if (newSelection.contains('restore')) {
                          performRestore(context, ref);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 4),
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: const Text('Import from Mangayomi'),
                    subtitle: const Text(
                      'Library, settings, trackers and credentials',
                      style: TextStyle(fontSize: 11),
                    ),
                    enabled: mangayomiSourceExists(),
                    onTap: () async {
                      final imported = await importMangayomiLibrary(
                        context,
                        ref,
                      );
                      debugPrint(
                        '[DataAndStorage] Mangayomi library import: $imported',
                      );
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.folder_copy_outlined),
                    title: const Text('Import downloads from Mangayomi'),
                    subtitle: const Text(
                      'downloads, mpv and local files',
                      style: TextStyle(fontSize: 11),
                    ),
                    enabled: mangayomiDownloadsExist(),
                    onTap: () => importMangayomiDownloads(context, ref),
                  ),
                ],
              ),
            ),
            ListTile(
              onTap: () => _showDataDirectoryDialog(context, ref),
              title: const Text('Data directory'),
              subtitle: Text(
                StorageProvider.dataDirLeaf,
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            ListTile(
              onTap: () => context.push('/backups'),
              title: Text(l10n.backups),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
            const RollbackLastChangeTile(),
            const MissingSourceCheckTile(),
            const DeleteSourceTile(),
            const MergeDuplicateMangaTile(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
              child: Row(
                children: [
                  Text(
                    l10n.group_cleanup,
                    style: TextStyle(fontSize: 13, color: context.primaryColor),
                  ),
                ],
              ),
            ),
            const DataMaintenanceTiles(),
            ListTile(
              onTap: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    final list = _getBackupFrequencyList(context);
                    return AlertDialog(
                      title: Text(l10n.backup_frequency),
                      content: SizedBox(
                        width: context.width(0.8),
                        child: RadioGroup(
                          groupValue: backupFrequency,
                          onChanged: (value) {
                            ref
                                .read(backupFrequencyStateProvider.notifier)
                                .set(value!);
                            Navigator.pop(context);
                          },
                          child: SuperListView.builder(
                            shrinkWrap: true,
                            itemCount: list.length,
                            itemBuilder: (context, index) {
                              return RadioListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.all(0),
                                value: index,
                                title: Row(children: [Text(list[index])]),
                              );
                            },
                          ),
                        ),
                      ),
                      actions: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () async {
                                Navigator.pop(context);
                              },
                              child: Text(
                                l10n.cancel,
                                style: TextStyle(color: context.primaryColor),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                );
              },
              title: Text(l10n.backup_frequency),
              subtitle: Text(
                _getBackupFrequencyList(context)[backupFrequency],
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            ListTile(
              onTap: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    const options = [0, 3, 5, 10, 20];
                    return AlertDialog(
                      title: Text(l10n.auto_backup_retention),
                      content: SizedBox(
                        width: context.width(0.8),
                        child: RadioGroup(
                          groupValue: autoBackupRetention,
                          onChanged: (value) {
                            ref
                                .read(autoBackupRetentionProvider.notifier)
                                .set(value!);
                            Navigator.pop(context);
                          },
                          child: SuperListView.builder(
                            shrinkWrap: true,
                            itemCount: options.length,
                            itemBuilder: (context, index) {
                              final value = options[index];
                              return RadioListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.all(0),
                                value: value,
                                title: Text(
                                  _backupRetentionLabel(context, value),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      actions: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () {
                                Navigator.pop(context);
                              },
                              child: Text(
                                l10n.cancel,
                                style: TextStyle(color: context.primaryColor),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                );
              },
              title: Text(l10n.auto_backup_retention),
              subtitle: Text(
                _backupRetentionLabel(context, autoBackupRetention),
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            SwitchListTile(
              title: Text(l10n.encrypt_backups),
              subtitle: Text(
                l10n.encrypt_backups_info,
                style: TextStyle(fontSize: 11),
              ),
              value: backupEncryptionEnabled,
              onChanged: (value) async {
                if (!value) {
                  await ref
                      .read(backupEncryptionEnabledProvider.notifier)
                      .set(false);
                  await BackupPasswordStorage.clear();
                  return;
                }
                final saved = await showBackupEncryptionPasswordDialog(context);
                if (saved == true) {
                  await ref
                      .read(backupEncryptionEnabledProvider.notifier)
                      .set(true);
                }
              },
            ),
            ListTile(
              title: Text(l10n.compression_level),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.compression_info(DeflateLevel.defaultCompression),
                    style: TextStyle(
                      fontSize: 11,
                      color: context.secondaryColor,
                    ),
                  ),
                  TvEscapableSlider(
                    enabled: isTv,
                    onDecrease: () => ref
                        .read(backupCompressionLevelProvider.notifier)
                        .set((compression - 1).clamp(0, 9)),
                    onIncrease: () => ref
                        .read(backupCompressionLevelProvider.notifier)
                        .set((compression + 1).clamp(0, 9)),
                    child: Slider(
                      min: 0,
                      max: 9,
                      divisions: 9,
                      value: compression.toDouble(),
                      label: compression.toString(),
                      onChanged: (value) {
                        ref
                            .read(backupCompressionLevelProvider.notifier)
                            .update(value.round());
                      },
                      onChangeEnd: (value) {
                        ref
                            .read(backupCompressionLevelProvider.notifier)
                            .set(value.round());
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (!Platform.isIOS)
              ListTile(
                onTap: () async {
                  String? result = await pickDirectoryPath(
                    linuxOptions: const LinuxOptions(lockParentWindow: true),
                  );

                  if (result != null) {
                    ref
                        .read(autoBackupLocationStateProvider.notifier)
                        .set(result);
                  }
                },
                title: Text(
                  '${l10n.backup_location} (${l10n.this_device_only})',
                ),
                subtitle: Text(
                  autoBackupLocation.$2.isEmpty
                      ? autoBackupLocation.$1
                      : autoBackupLocation.$2,
                  style: TextStyle(fontSize: 11, color: context.secondaryColor),
                ),
              ),
            ListTile(
              title: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: context.secondaryColor,
                    ),
                  ],
                ),
              ),
              subtitle: Text(
                l10n.backup_and_restore_warning_info,
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
              child: Row(
                children: [
                  Text(
                    l10n.storage,
                    style: TextStyle(fontSize: 13, color: context.primaryColor),
                  ),
                ],
              ),
            ),
            ListTile(
              title: Text(l10n.clear_chapter_and_episode_cache),
              onTap: () => ref
                  .read(totalChapterCacheSizeStateProvider.notifier)
                  .clearCache(),
              subtitle: Text(
                totalChapterCacheSize,
                style: TextStyle(fontSize: 11, color: context.secondaryColor),
              ),
            ),
            SwitchListTile(
              value: clearChapterCacheOnAppLaunch,
              title: Text(
                context.l10n.clear_chapter_or_episode_cache_on_app_launch,
              ),
              onChanged: (value) {
                ref
                    .read(clearChapterCacheOnAppLaunchStateProvider.notifier)
                    .set(value);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// The stored retention as a label. There is no singular l10n key, so 1 is
/// the one literal exception; it is not offered in the dialog but may remain
/// from an older or hand-edited value.
String _backupRetentionLabel(BuildContext context, int value) {
  final l10n = l10nLocalizations(context)!;
  if (value <= 0) return l10n.backup_retention_keep_all;
  if (value == 1) return '1 backup';
  return l10n.backup_retention_count(value);
}

List<String> _getBackupFrequencyList(BuildContext context) {
  final l10n = l10nLocalizations(context)!;
  return [
    l10n.off,
    l10n.every_6_hours,
    l10n.every_12_hours,
    l10n.daily,
    l10n.every_2_days,
    l10n.weekly,
  ];
}

/// Switches the data directory between Yuri-Reader and Mangayomi. On Android
/// the database is app-private and does not depend on the leaf, so the change
/// applies immediately. Desktop needs a restart, so it is confirmed first.
Future<void> _showDataDirectoryDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final current = StorageProvider.dataDirLeaf;
  final selected = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Text('Data directory'),
        content: RadioGroup<String>(
          groupValue: current,
          onChanged: (value) => Navigator.pop(dialogContext, value),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                value: 'Yuri-Reader',
                title: Text('Yuri-Reader'),
                subtitle: Text(
                  'Recommended. New installs keep their data here.',
                ),
              ),
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                value: 'Mangayomi',
                title: Text('Mangayomi'),
                subtitle: Text(
                  'Run directly on an existing Mangayomi folder, no copy.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  );
  if (selected == null || !context.mounted) return;
  if (selected == StorageProvider.dataDirLeaf) return;
  if (Platform.isAndroid) {
    StorageProvider.setDataDirectory(selected);
    // Refresh the tile subtitle without a provider round-trip.
    (context as Element).markNeedsBuild();
    return;
  }
  await confirmAndRestart(
    context,
    ref,
    reason:
        'Switching the data directory to "$selected" takes effect after a '
        'restart.',
    onConfirmed: () async {
      StorageProvider.setDataDirectory(selected);
    },
  );
}
