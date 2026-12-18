import 'package:flutter/services.dart';
import '../widgets/device_status.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../l10n/localized_text.dart';
import '../providers/session_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/app_alert.dart';
import '../widgets/tab_patients.dart';
import '../widgets/tab_prepare_session.dart';
import '../widgets/tab_scan.dart';
import '../widgets/tab_analysis.dart';
import '../widgets/tab_history.dart';

class AnalysisDashboard extends StatefulWidget {
  const AnalysisDashboard({super.key});

  @override
  State<AnalysisDashboard> createState() => _AnalysisDashboardState();
}

class _AnalysisDashboardState extends State<AnalysisDashboard>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 6, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showBlockedMessage(BuildContext context, String message) {
    AppAlert.show(context, message, tone: AppAlertTone.error);
  }

  void _showSettingsDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final languageController = AppLanguageScope.controllerOf(dialogContext);
        final language = languageController.language;
        return AlertDialog(
          backgroundColor: AppColors.panel,
          title: const Row(
            children: [
              Icon(Icons.settings_outlined, color: AppColors.accent),
              SizedBox(width: 10),
              Text('Cài đặt'),
            ],
          ),
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ngôn ngữ giao diện',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Chọn ngôn ngữ sử dụng trong toàn bộ phần mềm.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AppLanguage>(
                    segments: const [
                      ButtonSegment(
                        value: AppLanguage.vietnamese,
                        icon: Icon(Icons.language, size: 18),
                        label: Text('Tiếng Việt'),
                      ),
                      ButtonSegment(
                        value: AppLanguage.english,
                        icon: Icon(Icons.translate, size: 18),
                        label: Text('English'),
                      ),
                    ],
                    selected: {language},
                    showSelectedIcon: true,
                    onSelectionChanged: (selection) {
                      languageController.setLanguage(selection.first);
                    },
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Thuật ngữ lâm sàng và cơ sinh học được giữ nhất quán.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Lựa chọn được lưu tự động.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ĐÓNG'),
            ),
          ],
        );
      },
    );
  }

  void _handleMenuSelection(
      BuildContext context, SessionProvider provider, int value) {
    if (provider.activeSession?.isRecording == true &&
        value != 2 &&
        value != 9 &&
        value != 10) {
      _showBlockedMessage(context, 'Hãy dừng ghi trước khi chuyển màn hình.');
      return;
    }
    if (value >= 0 && value <= 5) {
      final targetIndex = value;
      String? blockedMessage;

      if (targetIndex == 1) {
        if (provider.activePatient == null) {
          blockedMessage = 'Vui lòng chọn hoặc thêm bệnh nhân tại Tab 1 trước.';
        }
      } else if (targetIndex == 2) {
        if (provider.activePatient == null) {
          blockedMessage = 'Vui lòng chọn hoặc thêm bệnh nhân tại Tab 1 trước.';
        } else if (provider.activeSession == null) {
          blockedMessage = 'Vui lòng chuẩn bị phiên khám tại Tab 2 trước.';
        }
      } else if (targetIndex == 3) {
        if (provider.activePatient == null) {
          blockedMessage =
              'Vui lòng chọn bệnh nhân và khởi động phiên khám trước.';
        } else if (provider.activeSession == null) {
          blockedMessage =
              'Chưa có phiên khám nào. Vui lòng bắt đầu tại Tab 1.';
        }
      } else if (targetIndex == 4) {
        if (provider.activePatient == null) {
          blockedMessage = 'Vui lòng chọn bệnh nhân để xem lịch sử khám.';
        }
      }

      if (blockedMessage != null) {
        _showBlockedMessage(context, blockedMessage);
      } else {
        provider.setTabIndex(targetIndex);
      }
    } else if (value == 8) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const AddPatientDialog(),
      );
    } else if (value == 9) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.panel,
          title: const Row(
            children: [
              Icon(Icons.storage, color: AppColors.accent),
              SizedBox(width: 8),
              Text('Kết nối Cơ sở dữ liệu SQLite'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _dbInfoItem(
                  'Công nghệ lưu trữ', 'SQLite 3 (Relational Database)'),
              _dbInfoItem('Vị trí Tệp dữ liệu', 'backend/gait_analysis.db'),
              _dbInfoItem('Bảng lưu trữ',
                  'patients, sessions, scans, segments, clinical_notes, exercises, practice_attempts'),
              _dbInfoItem('Trạng thái kết nối',
                  'ONLINE (Connected via FastAPI on :8000)'),
              _dbInfoItem('Số hồ sơ bệnh án hiện tại',
                  '${provider.patients.length} hồ sơ'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('ĐÓNG',
                  style: TextStyle(
                      color: AppColors.accent, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
    } else if (value == 10) {
      _showSettingsDialog(context);
    }
  }

  Widget _dbInfoItem(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          Text(value,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary)),
        ],
      ),
    );
  }

  Widget _buildMenuButton(BuildContext context, SessionProvider provider) {
    const accountIcon = Icons.person;

    return PopupMenuButton<int>(
      color: AppColors.panel,
      surfaceTintColor: Colors.transparent,
      offset: const Offset(0, 48),
      constraints: const BoxConstraints(minWidth: 230, maxWidth: 380),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.sidebar,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 10,
              backgroundColor: AppColors.accent.withValues(alpha: 0.2),
              child: const Icon(accountIcon, size: 12, color: AppColors.accent),
            ),
            const SizedBox(width: 8),
            const Text(
              'K\u1ef9 thu\u1eadt vi\u00ean',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.arrow_drop_down,
                size: 16, color: AppColors.textSecondary),
          ],
        ),
      ),
      onSelected: (value) {
        _handleMenuSelection(context, provider, value);
      },
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: 8,
          child: Row(
            children: [
              Icon(Icons.add, size: 18, color: AppColors.accent),
              SizedBox(width: 10),
              Text('Thêm bệnh án mới',
                  style: TextStyle(
                      fontSize: 13,
                      color: AppColors.accent,
                      fontWeight: FontWeight.bold)),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 9,
          child: Row(
            children: [
              Icon(Icons.storage_outlined,
                  size: 18, color: AppColors.textSecondary),
              SizedBox(width: 10),
              Text('Thông tin Cơ sở dữ liệu', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 10,
          child: Row(
            children: [
              Icon(Icons.settings_outlined,
                  size: 18, color: AppColors.textSecondary),
              SizedBox(width: 10),
              Text('Cài đặt', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SessionProvider>();

    if (_tabController.index != provider.activeTabIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _tabController.animateTo(provider.activeTabIndex);
        }
      });
    }

    final compactScreen = MediaQuery.sizeOf(context).width < 900;
    final mode = _mode ?? (compactScreen ? 1 : 2);
    final patient = provider.activePatient;
    final overlay = MediaQuery.sizeOf(context).width < 620 && mode == 2;
    final width = mode == 2
        ? 205.0
        : mode == 1
            ? 64.0
            : 0.0;
    void restore() =>
        setState(() => _mode = _previous ?? (compactScreen ? 1 : 2));
    void hide() => setState(() {
          _previous = mode;
          _mode = 0;
        });
    Widget destination(int index) {
      final selected = provider.activeTabIndex == index;
      return Padding(
          padding: const EdgeInsets.fromLTRB(6, 3, 6, 3),
          child: Tooltip(
              message: index == 2 ? 'Scan' : context.tr(_labels[index]),
              child: Material(
                  color:
                      selected ? const Color(0xff255cd3) : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () {
                        _handleMenuSelection(context, provider, index);
                        if (overlay) setState(() => _mode = 1);
                      },
                      child: SizedBox(
                          height: 48,
                          child: Row(
                              mainAxisAlignment: mode == 2
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.center,
                              children: [
                                if (mode == 2) const SizedBox(width: 14),
                                Icon(_icons[index],
                                    size: 21, color: Colors.white),
                                if (mode == 2) ...[
                                  const SizedBox(width: 12),
                                  Flexible(
                                      child: Text(_labels[index],
                                          translate: index != 2,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white)))
                                ],
                              ]))))));
    }

    final menu = ColoredBox(
        key: ValueKey(mode == 2 ? 'nav-expanded' : 'nav-compact'),
        color: const Color(0xff112642),
        child: Column(children: [
          SizedBox(
              height: 56,
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.insights, color: Color(0xff96e2ff)),
                if (mode == 2) ...[
                  const SizedBox(width: 10),
                  const Flexible(
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('AI-ProGait',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700))))
                ],
              ])),
          const Divider(color: Color(0xff34506c), height: 1),
          Expanded(
              child: ListView(
                  padding: const EdgeInsets.only(top: 14),
                  children: [for (int i = 0; i < 5; i++) destination(i)])),
          destination(5),
          IconButton(
              tooltip: mode == 2 ? 'Thu gọn menu' : 'Mở rộng menu',
              onPressed: () => setState(() => _mode = mode == 2 ? 1 : 2),
              icon: Icon(
                  mode == 2
                      ? Icons.keyboard_double_arrow_left
                      : Icons.keyboard_double_arrow_right,
                  color: Colors.white)),
        ]));
    return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (ModalRoute.of(context)?.isCurrent != true) return;
            if (mode == 0) {
              restore();
            } else if (overlay) {
              setState(() => _mode = 1);
            }
          }
        },
        child: Focus(
            autofocus: true,
            child: Scaffold(
                body: Stack(children: [
              Row(children: [
                SizedBox(
                    width: overlay ? 0 : width,
                    child: mode == 0 || overlay ? null : menu),
                Expanded(
                    child: Column(children: [
                  SizedBox(
                      height: 54,
                      child: AppBar(
                          automaticallyImplyLeading: false,
                          backgroundColor: Colors.white,
                          titleSpacing: 0,
                          leading: IconButton(
                              tooltip: mode == 0 ? 'Hiện menu' : 'Ẩn menu',
                              onPressed: mode == 0 ? restore : hide,
                              icon: Icon(
                                  mode == 0 ? Icons.menu : Icons.open_in_full)),
                          title: Text(
                              patient == null
                                  ? _labels[provider.activeTabIndex]
                                  : '${patient.name}   ›   ${patient.prostheticLeg.name == "left" ? "Chân giả trái" : "Chân giả phải"}   ›   ${_labels[provider.activeTabIndex]}',
                              translate: provider.activeTabIndex != 2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14)),
                          actions: [
                            Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Center(
                                    child: _buildMenuButton(context, provider)))
                          ])),
                  Expanded(
                      child: TabBarView(
                          controller: _tabController,
                          physics: const NeverScrollableScrollPhysics(),
                          children: const [
                        TabPatients(),
                        TabPrepareSession(),
                        TabScan(),
                        TabAnalysis(),
                        TabHistory(useRecordingSources: true),
                        DeviceStatus()
                      ])),
                ])),
              ]),
              if (overlay) ...[
                Positioned.fill(
                    child: GestureDetector(
                        onTap: () => setState(() => _mode = 1),
                        child: const ColoredBox(color: Colors.black26))),
                Positioned(
                    left: 0, bottom: 0, top: 0, width: width, child: menu)
              ],
            ]))));
  }

  int? _mode, _previous;
  static const _labels = [
    'Người bệnh',
    'Chuẩn bị',
    'Scan',
    'Phân tích',
    'Lịch sử',
    'Thiết bị'
  ];
  static const _icons = [
    Icons.people_outline,
    Icons.assignment_turned_in_outlined,
    Icons.videocam_outlined,
    Icons.show_chart_rounded,
    Icons.history,
    Icons.bluetooth
  ];
}
