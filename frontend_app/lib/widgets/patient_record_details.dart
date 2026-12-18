import 'package:flutter/material.dart' hide Text;

import '../l10n/app_language.dart';
import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import '../theme/app_theme.dart';

class PatientRecordDetails extends StatelessWidget {
  const PatientRecordDetails({
    super.key,
    required this.patient,
    required this.onEdit,
    required this.onNewSession,
    required this.onOpenSession,
    this.onHistory, this.onPrepare,
  });

  final Patient patient;
  final VoidCallback? onEdit;
  final VoidCallback? onNewSession;
  final ValueChanged<GaitSession> onOpenSession;
  final VoidCallback? onHistory,onPrepare;

  @override
  Widget build(BuildContext context) {
    final sessions = patient.sessions.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final latest = sessions
        .where((session) => !session.isReference && !session.isPracticeMode)
        .firstOrNull;
    final condition = _RecordCard(
      title: 'Tình trạng và tiền sử',
      icon: Icons.medical_information_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RecordNote(
              value: patient.injuryHistory,
              emptyLabel: 'Chưa có thông tin tiền sử bệnh lý.'),
          const SizedBox(height: 16),
          const Text('Mục tiêu phục hồi',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          _RecordNote(
              value: patient.treatmentGoals,
              emptyLabel: 'Chưa có thông tin mục tiêu điều trị.'),
        ],
      ),
    );
    final recent = _RecordCard(
      title: 'Phiên đánh giá gần nhất',
      icon: Icons.event_available_outlined,
      child: latest == null
          ? const Text('Chưa có phiên đánh giá.',
              style: TextStyle(color: AppColors.textSecondary))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_date(context, latest.createdAt),
                    translate: false,
                    style: const TextStyle(
                        fontSize: 23, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      _SessionResult(session: latest),
                      OutlinedButton.icon(
                        key: const ValueKey('patient-latest-session'),
                        onPressed: () => onOpenSession(latest),
                        icon: const Icon(Icons.analytics_outlined, size: 17),
                        label: const Text('Mở phiên'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );

    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        _PatientOverview(
            patient: patient, onEdit: onEdit, onNewSession: onNewSession),
        Wrap(spacing:10,children:[
          if(onPrepare!=null)TextButton.icon(onPressed:onPrepare,icon:const Icon(Icons.assignment_outlined),label:const Text('Chuẩn bị')),
          if(onHistory!=null)TextButton.icon(onPressed:onHistory,icon:const Icon(Icons.history),label:const Text('Lịch sử')),
        ]),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, constraints) {
          if (constraints.maxWidth < 680) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [condition, const SizedBox(height: 16), recent],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: condition),
              const SizedBox(width: 16),
              Expanded(child: recent),
            ],
          );
        }),
        const SizedBox(height: 16),
        _RecordCard(
          title: 'Lịch sử các phiên',
          icon: Icons.history,
          child: sessions.isEmpty
              ? const Text('Chưa có phiên đánh giá.',
                  style: TextStyle(color: AppColors.textSecondary))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final session in sessions) ...[
                      if (session != sessions.first) const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_date(context, session.createdAt),
                            translate: false,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            Text(session.isReference
                                ? 'Phiên tham chiếu'
                                : session.isPracticeMode
                                    ? 'Phiên thực hành'
                                    : 'Phiên đánh giá'),
                            _SessionResult(session: session),
                          ],
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => onOpenSession(session),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

String _date(BuildContext context, DateTime date) {
  final local = date.toLocal();
  final formatter = MaterialLocalizations.of(context);
  return '${formatter.formatCompactDate(local)} · '
      '${formatter.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

class _PatientOverview extends StatelessWidget {
  const _PatientOverview({
    required this.patient,
    required this.onEdit,
    required this.onNewSession,
  });

  final Patient patient;
  final VoidCallback? onEdit;
  final VoidCallback? onNewSession;

  @override
  Widget build(BuildContext context) {
    final measurements = <(String, String)>[
      ('Tuổi', '${patient.age} tuổi'),
      ('Chiều cao', '${patient.heightCm} cm'),
      ('Cân nặng', '${patient.weightKg} kg'),
      ('Dài chân trái', _length(patient.leftLegLengthCm)),
      ('Dài chân phải', _length(patient.rightLegLengthCm)),
      ('Chân lành sinh học', _side(patient.healthyLeg)),
      ('Chân giả lắp đặt', _side(patient.prostheticLeg)),
    ];
    return _RecordCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent,
                radius: 25,
                child: Icon(Icons.person_outline, size: 28),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                        header: true,
                        child: Text(patient.name,
                            translate: false,
                            style: const TextStyle(
                                fontSize: 24, fontWeight: FontWeight.w700))),
                    const SizedBox(height: 3),
                    Text(
                        '${context.tr('Mã định danh bệnh án')} · ${patient.id}',
                        translate: false,
                        style: const TextStyle(color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          LayoutBuilder(builder: (context, constraints) {
            const gap = 8.0;
            final columns = constraints.maxWidth < 460 ? 2 : 4;
            final width =
                (constraints.maxWidth - (columns - 1) * gap) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (label, value) in measurements)
                  Container(
                    width: width,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label,
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textSecondary)),
                        const SizedBox(height: 4),
                        Text(value,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
              ],
            );
          }),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                onPressed: onNewSession,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Tạo phiên đánh giá'),
              ),
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('Chỉnh sửa hồ sơ'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _length(double? value) => value == null ? 'Chưa đo' : '$value cm';
  String _side(LegSide side) =>
      side == LegSide.left ? 'Chân Trái (L)' : 'Chân Phải (R)';
}

class _SessionResult extends StatelessWidget {
  const _SessionResult({required this.session});

  final GaitSession session;

  @override
  Widget build(BuildContext context) {
    final count = session.scans.length + (session.baseline == null ? 0 : 1);
    return Text(
      count == 0
          ? context.tr('Chưa có bản phân tích')
          : context
              .tr('{count} bản phân tích')
              .replaceFirst('{count}', '$count'),
      translate: false,
      style: TextStyle(
        fontSize: 12,
        color: count == 0 ? AppColors.textSecondary : AppColors.accentGreen,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _RecordNote extends StatelessWidget {
  const _RecordNote({required this.value, required this.emptyLabel});

  final String value;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final hasValue = value.trim().isNotEmpty;
    return Text(hasValue ? value : emptyLabel,
        translate: !hasValue,
        style: TextStyle(
            height: 1.45,
            color: hasValue ? AppColors.textPrimary : AppColors.textSecondary));
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.child, this.title, this.icon});

  final Widget child;
  final String? title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: AppColors.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null) ...[
                Row(
                  children: [
                    Icon(icon, size: 18, color: AppColors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Semantics(
                            header: true,
                            child: Text(title!,
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700)))),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              child,
            ],
          ),
        ),
      );
}
