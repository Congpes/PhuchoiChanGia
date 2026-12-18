import 'recording_history_workspace.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import '../providers/session_provider.dart';
import '../theme/app_theme.dart';
import 'comparison_summary.dart';
import 'history_clearance_card.dart';
import 'history_comparison_chart.dart';

class TabHistory extends StatefulWidget {
  const TabHistory({super.key, this.useRecordingSources=false});
  final bool useRecordingSources;

  @override
  State<TabHistory> createState() => _TabHistoryState();
}

class _TabHistoryState extends State<TabHistory> {
  String? _selectionPatientId;
  String? _selectedSessionId;
  String? _selectedSessionBId;
  String? _selectedScanAId;
  String? _selectedScanBId;

  static String _date(DateTime value) {
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  ScanResult? _scanById(List<ScanResult> scans, String? id) {
    if (id == null) return null;
    for (final scan in scans) {
      if (scan.id == id) return scan;
    }
    return null;
  }

  GaitSession? _sessionById(List<GaitSession> sessions, String? id) {
    if (id == null) return null;
    for (final session in sessions) {
      if (session.id == id) return session;
    }
    return null;
  }

  double? _metric(ScanResult? scan, String metric, LegSide side) {
    if (scan == null) return null;
    final knee = side == LegSide.left ? scan.leftKnee : scan.rightKnee;
    return switch (metric) {
      'Tốc độ đi bộ ước tính' => scan.estimatedWalkingSpeedMps,
      'ROM' => finiteCurveRange(knee),
      'Góc gập gối lớn nhất' => finiteCurveMaximum(knee),
      'Góc duỗi gối lớn nhất' => finiteCurveMinimum(knee),
      'Độ dao động xương chậu' => finiteCurveRange(scan.pelvicTilt),
      'Nhịp bước' => finiteNumber(scan.cadence),
      'Chiều dài sải chân' => finiteNumber(scan.strideLength),
      _ => null,
    };
  }

  List<Widget> _measurementCards(
    BuildContext context,
    ScanResult? scanA,
    ScanResult? scanB,
    LegSide side, {
    required double width,
  }) {
    const definitions = <(String, String, int)>[
      ('ROM', '°', 1),
      ('Góc gập gối lớn nhất', '°', 1),
      ('Góc duỗi gối lớn nhất', '°', 1),
      ('Độ dao động xương chậu', '°', 1),
      ('Nhịp bước', 'bước/phút', 1),
      ('Chiều dài sải chân', 'm', 2),
      ('Tốc độ đi bộ ước tính', 'm/s', 2),
    ];
    Widget summary((String, String, int) definition) {
      final card = ComparisonSummary(
        key: ValueKey('history-metric-${definition.$1}'),
        metric: definition.$1,
        before: _metric(scanA, definition.$1, side),
        after: _metric(scanB, definition.$1, side),
        unit: definition.$2,
        precision: definition.$3,
      );
      if (definition.$1 == 'Tốc độ đi bộ ước tính') {
        return Tooltip(
          message: context.tr(
              'Nhịp bước × chiều dài sải ước tính / 120. Chiều dài sải được ước tính từ chiều cao và nhịp chuyển động.'),
          child: card,
        );
      }
      return card;
    }

    return [
      for (final definition in definitions)
        SizedBox(width: width, child: summary(definition)),
      SizedBox(
          width: width,
          child: HistoryClearanceCard(scanA: scanA, scanB: scanB)),
    ];
  }

  Widget _notesSection(
    BuildContext context,
    ScanResult? scanA,
    ScanResult? scanB, {
    bool initiallyExpanded = false,
  }) {
    final notes = <(String, ScanResult)>[
      if (scanA?.actualAdjustmentNotes.trim().isNotEmpty == true)
        ('Lần đo A', scanA!),
      if (scanB?.actualAdjustmentNotes.trim().isNotEmpty == true)
        ('Lần đo B', scanB!),
    ];
    return Card(
      child: ExpansionTile(
        key: const ValueKey('history-notes'),
        initiallyExpanded: initiallyExpanded,
        title: const Text('Ghi chú kỹ thuật viên',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: notes.isEmpty
            ? [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Chưa có ghi chú được lưu.',
                      style: TextStyle(color: AppColors.textSecondary)),
                ),
              ]
            : [
                for (final note in notes) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(note.$1,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(note.$2.actualAdjustmentNotes,
                        translate: false, style: const TextStyle(height: 1.4)),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
      ),
    );
  }

  String _scanOptionLabel(BuildContext context, ScanResult scan) {
    final date = scan.recordedAt == null
        ? context.tr('Chưa có ngày ghi')
        : _date(scan.recordedAt!);
    final label = scan.label.trim().isEmpty ? scan.id : scan.label.trim();
    return '$label · ${scan.id} · $date';
  }

  Widget _selector<T>({
    required BuildContext context,
    required String keyName,
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?>? onChanged,
    String? hint,
  }) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: context.tr(label),
        border: const OutlineInputBorder(),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: ValueKey(keyName),
          value: value,
          isExpanded: true,
          menuMaxHeight: 420,
          itemHeight: null,
          hint: hint == null ? null : Text(hint),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _scanSelector(
    BuildContext context, {
    required List<ScanResult> scans,
    required String keyName,
    required String label,
    required ScanResult? selected,
    required String? counterpartId,
    required ValueChanged<String?> onChanged,
  }) {
    return _selector<String>(
      context: context,
      keyName: keyName,
      label: label,
      value: selected?.id,
      hint: context.tr('Chọn lần đo'),
      items: [
        for (final scan in scans)
          DropdownMenuItem<String>(
            value: scan.id,
            enabled: scan.id != counterpartId,
            child: Tooltip(
              message: _scanOptionLabel(context, scan),
              child: Text(_scanOptionLabel(context, scan),
                  translate: false,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14)),
            ),
          ),
      ],
      onChanged: scans.isEmpty ? null : onChanged,
    );
  }

  void _openReport(
    BuildContext context,
    Patient patient,
    GaitSession session,
    GaitSession sessionB,
    ScanResult? scanA,
    ScanResult? scanB,
  ) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final sideLabel =
            context.tr(patient.prostheticLeg == LegSide.left ? 'Trái' : 'Phải');
        return AlertDialog(
          title: const Text('Bản xem trước',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760, maxHeight: 560),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${context.tr('Người bệnh')}: ${patient.name}',
                      translate: false),
                  const SizedBox(height: 4),
                  Text(
                      '${context.tr('Phiên A')}: ${session.id} · ${_date(session.createdAt)}',
                      translate: false),
                  Text(
                      '${context.tr('Phiên B')}: ${sessionB.id} · ${_date(sessionB.createdAt)}',
                      translate: false),
                  Text('${context.tr('Gối chân giả')}: $sideLabel',
                      translate: false),
                  if (scanA != null)
                    Text(
                        '${context.tr('Lần đo A')}: ${_scanOptionLabel(context, scanA)}',
                        translate: false),
                  if (scanB != null)
                    Text(
                        '${context.tr('Lần đo B')}: ${_scanOptionLabel(context, scanB)}',
                        translate: false),
                  const SizedBox(height: 16),
                  for (final card in _measurementCards(
                    context,
                    scanA,
                    scanB,
                    patient.prostheticLeg,
                    width: 560,
                  )) ...[
                    card,
                    const SizedBox(height: 8),
                  ],
                  _notesSection(context, scanA, scanB, initiallyExpanded: true),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('history-report-close'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Đóng'),
            ),
          ],
        );
      },
    );
  }

  Widget _emptyState(
    BuildContext context,
    String message,
    SessionProvider provider,
  ) =>
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history, size: 40, color: AppColors.accent),
                  const SizedBox(height: 12),
                  Text(message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16)),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => provider.setTabIndex(0),
                    icon: const Icon(Icons.people_outline),
                    label: const Text('Đến Hồ sơ'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if(widget.useRecordingSources)return const RecordingHistoryWorkspace();
    final provider = context.watch<SessionProvider>();
    final patient = provider.activePatient;
    if (patient == null) {
      return _emptyState(context, 'Chưa chọn người bệnh.', provider);
    }

    final sessions = patient.sessions;
    final samePatient = _selectionPatientId == patient.id;
    final rememberedSession = samePatient ? _selectedSessionId : null;
    final session = _sessionById(sessions, rememberedSession) ??
        _sessionById(sessions, provider.activeSession?.id) ??
        (sessions.isNotEmpty ? sessions.last : null);
    if (session == null) {
      return _emptyState(context, 'Người bệnh này chưa có phiên đo.', provider);
    }

    final sessionB =
        _sessionById(sessions, samePatient ? _selectedSessionBId : null) ??
            session;
    final sameSession = session.id == sessionB.id;
    final scans = session.scans;
    final rememberedA = samePatient && rememberedSession == session.id
        ? _scanById(scans, _selectedScanAId)
        : null;
    final rememberedB = samePatient && _selectedSessionBId == sessionB.id
        ? _scanById(sessionB.scans, _selectedScanBId)
        : null;
    final scanA = rememberedA ??
        scans.cast<ScanResult?>().firstWhere(
              (scan) =>
                  scan != null && (!sameSession || scan.id != rememberedB?.id),
              orElse: () => null,
            );
    final scanB =
        rememberedB != null && (!sameSession || rememberedB.id != scanA?.id)
            ? rememberedB
            : sessionB.scans.cast<ScanResult?>().firstWhere(
                  (scan) =>
                      scan != null && (!sameSession || scan.id != scanA?.id),
                  orElse: () => null,
                );

    if (_selectionPatientId != patient.id ||
        _selectedSessionId != session.id ||
        _selectedSessionBId != sessionB.id ||
        _selectedScanAId != scanA?.id ||
        _selectedScanBId != scanB?.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            context.read<SessionProvider>().activePatient?.id != patient.id) {
          return;
        }
        if (_selectionPatientId == patient.id &&
            _selectedSessionId == session.id &&
            _selectedSessionBId == sessionB.id &&
            _selectedScanAId == scanA?.id &&
            _selectedScanBId == scanB?.id) {
          return;
        }
        setState(() {
          _selectionPatientId = patient.id;
          _selectedSessionId = session.id;
          _selectedSessionBId = sessionB.id;
          _selectedScanAId = scanA?.id;
          _selectedScanBId = scanB?.id;
        });
      });
    }

    final selectedSide = patient.prostheticLeg;
    final curveA = scanA == null
        ? null
        : selectedSide == LegSide.left
            ? scanA.leftKnee
            : scanA.rightKnee;
    final curveB = scanB == null
        ? null
        : selectedSide == LegSide.left
            ? scanB.leftKnee
            : scanB.rightKnee;

    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1200;
      final contentWidth = math.max(0.0, constraints.maxWidth - 48);
      final sideLabel =
          context.tr(selectedSide == LegSide.left ? 'Trái' : 'Phải');
      final summaryCards = _measurementCards(
        context,
        scanA,
        scanB,
        selectedSide,
        width: wide
            ? 352
            : contentWidth >= 600
                ? (contentWidth - 16) / 2
                : contentWidth,
      );

      return SingleChildScrollView(
        key: const ValueKey('history-scroll-view'),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1680),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(builder: (context, headerConstraints) {
                    final title = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Lịch sử',
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                )),
                        const SizedBox(height: 4),
                        Text('${context.tr('Người bệnh')}: ${patient.name}',
                            translate: false,
                            style: const TextStyle(
                                fontSize: 15, color: AppColors.textSecondary)),
                      ],
                    );
                    final actions = Column(
                      crossAxisAlignment: headerConstraints.maxWidth < 600
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.end,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('history-report-preview'),
                          onPressed: scanA == null && scanB == null
                              ? null
                              : () => _openReport(
                                    context,
                                    patient,
                                    session,
                                    sessionB,
                                    scanA,
                                    scanB,
                                  ),
                          icon: const Icon(Icons.article_outlined),
                          label: const Text('Xem báo cáo'),
                        ),
                        const SizedBox(height: 4),
                        const Text('Xuất PDF chưa khả dụng',
                            style: TextStyle(
                                fontSize: 12, color: AppColors.textSecondary)),
                      ],
                    );
                    if (headerConstraints.maxWidth < 600) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [title, const SizedBox(height: 12), actions],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: title),
                        const SizedBox(width: 16),
                        actions,
                      ],
                    );
                  }),
                  const SizedBox(height: 20),
                  Wrap(spacing: 16, runSpacing: 12, children: [
                    for (final isA in [true, false])
                      SizedBox(
                        width: contentWidth >= 680
                            ? (math.min(contentWidth, 1632) - 16) / 2
                            : contentWidth,
                        child: _selector<String>(
                          context: context,
                          keyName: isA
                              ? 'history-session-selector'
                              : 'history-session-b-selector',
                          label: isA ? 'Phiên A' : 'Phiên B',
                          value: isA ? session.id : sessionB.id,
                          items: [
                            for (final item in sessions)
                              DropdownMenuItem<String>(
                                value: item.id,
                                child: Tooltip(
                                  message:
                                      '${item.id} · ${_date(item.createdAt)} · ${item.scans.length} ${context.tr('lần đo')}',
                                  child: Text(
                                    '${item.id} · ${_date(item.createdAt)} · ${item.scans.length} ${context.tr('lần đo')}',
                                    translate: false,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14),
                                  ),
                                ),
                              ),
                          ],
                          onChanged: (id) {
                            if (id == null) return;
                            setState(() {
                              _selectionPatientId = patient.id;
                              if (isA) {
                                _selectedSessionId = id;
                                _selectedScanAId = null;
                              } else {
                                _selectedSessionBId = id;
                                _selectedScanBId = null;
                              }
                            });
                          },
                        ),
                      ),
                  ]),
                  const SizedBox(height: 16),
                  LayoutBuilder(builder: (context, selectorConstraints) {
                    final selectorWidth = selectorConstraints.maxWidth >= 680
                        ? (selectorConstraints.maxWidth - 16) / 2
                        : selectorConstraints.maxWidth;
                    return Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: selectorWidth,
                          child: _scanSelector(
                            context,
                            scans: scans,
                            keyName: 'history-scan-a-selector',
                            label: 'Lần đo A',
                            selected: scanA,
                            counterpartId: sameSession ? scanB?.id : null,
                            onChanged: (id) => setState(() {
                              _selectionPatientId = patient.id;
                              _selectedSessionId = session.id;
                              _selectedScanAId = id;
                              _selectedScanBId = scanB?.id;
                            }),
                          ),
                        ),
                        SizedBox(
                          width: selectorWidth,
                          child: _scanSelector(
                            context,
                            scans: sessionB.scans,
                            keyName: 'history-scan-b-selector',
                            label: 'Lần đo B',
                            selected: scanB,
                            counterpartId: sameSession ? scanA?.id : null,
                            onChanged: (id) => setState(() {
                              _selectionPatientId = patient.id;
                              _selectedSessionId = session.id;
                              _selectedScanAId = scanA?.id;
                              _selectedScanBId = id;
                            }),
                          ),
                        ),
                      ],
                    );
                  }),
                  const SizedBox(height: 8),
                  Text('${context.tr('Chân giả')}: $sideLabel',
                      style: const TextStyle(
                          fontSize: 15,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500)),
                  if (scanA == null && scanB == null) ...[
                    const SizedBox(height: 8),
                    const Text('Phiên này chưa có lần đo.',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ] else if (sameSession && scans.length == 1) ...[
                    const SizedBox(height: 8),
                    const Text(
                        'Chọn hai lần đo để xem so sánh. Hiện có một lần đo.',
                        style: TextStyle(color: AppColors.textSecondary)),
                  ],
                  const SizedBox(height: 12),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 430,
                            child: HistoryComparisonChart(
                              key: const ValueKey('history-chart'),
                              curveA: curveA,
                              curveB: curveB,
                              title: context.tr(selectedSide == LegSide.left
                                  ? 'Gập duỗi khớp gối trái'
                                  : 'Gập duỗi khớp gối phải'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 360,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final card in summaryCards) ...[
                                card,
                                const SizedBox(height: 8),
                              ],
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    SizedBox(
                      height: 430,
                      child: HistoryComparisonChart(
                        key: const ValueKey('history-chart'),
                        curveA: curveA,
                        curveB: curveB,
                        title: context.tr(selectedSide == LegSide.left
                            ? 'Gập duỗi khớp gối trái'
                            : 'Gập duỗi khớp gối phải'),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: summaryCards,
                    ),
                  ],
                  const SizedBox(height: 16),
                  _notesSection(context, scanA, scanB),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      key: const ValueKey('history-open-analysis'),
                      onPressed: () {
                        provider.selectSession(session);
                        provider.setTabIndex(3);
                      },
                      icon: const Icon(Icons.analytics_outlined),
                      label: Text(sameSession
                          ? 'Mở Phân tích cho phiên này'
                          : 'Mở Phân tích cho phiên A'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}
