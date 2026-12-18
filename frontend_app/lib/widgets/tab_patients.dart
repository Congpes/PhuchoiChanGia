import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../l10n/localized_text.dart';
import '../models/gait_data.dart';
import '../providers/session_provider.dart';
import '../theme/app_theme.dart';
import 'app_alert.dart';
import 'patient_record_details.dart';

class TabPatients extends StatefulWidget {
  const TabPatients({super.key});

  @override
  State<TabPatients> createState() => _TabPatientsState();
}

class _TabPatientsState extends State<TabPatients> {
  bool _showDetailsOnNarrow = false;

  Future<void> _showPatientDialog(Patient? patient) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AddPatientDialog(patient: patient),
    );
    if (saved == true && mounted) {
      setState(() => _showDetailsOnNarrow = true);
    }
  }

  Future<void> _startSession() async {
    final provider = context.read<SessionProvider>();
    if (provider.activePatient == null || provider.isLoading) return;
    try {
      await provider.startNewSession();
      if (!mounted) return;
      AppAlert.show(
        context,
        'Khởi tạo phiên kiểm định mới thành công! Đang chuyển hướng...',
        tone: AppAlertTone.success,
      );
    } catch (_) {
      if (!mounted) return;
      AppAlert.show(context, 'Không tạo được phiên đánh giá.',
          tone: AppAlertTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SessionProvider>();
    final patient = provider.activePatient;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 860;
        final showDetails = !wide && _showDetailsOnNarrow && patient != null;
        final directory = _PatientDirectory(
          patients: provider.patients,
          selectedId: patient?.id,
          isLoading: provider.isLoading,
          unavailable: provider.patientListUnavailable,
          onRefresh: provider.fetchPatients,
          onSelected: (value) {
            FocusManager.instance.primaryFocus?.unfocus();
            provider.selectPatient(value);
            setState(() => _showDetailsOnNarrow = true);
          },
        );
        final details = patient == null
            ? const Center(
                child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('Vui lòng chọn hoặc thêm bệnh nhân để tiếp tục',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textSecondary)),
              ))
            : PatientRecordDetails(
                key: ValueKey(patient.id),
                patient: patient,
                onEdit: provider.isLoading
                    ? null
                    : () => _showPatientDialog(patient),
                onNewSession: provider.isLoading ? null : _startSession,
                onPrepare:()=>provider.setTabIndex(1),
                onHistory:()=>provider.setTabIndex(4),
                onOpenSession: (session) {
                  provider.selectSession(session);
                  provider.setTabIndex(3);
                },
              );

        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (showDetails)
                    IconButton(
                      onPressed: () =>
                          setState(() => _showDetailsOnNarrow = false),
                      tooltip: context.tr('Về danh sách'),
                      icon: const Icon(Icons.arrow_back),
                    ),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: const Text('Quản lý người bệnh',
                          style: TextStyle(
                              fontSize: 25, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (wide)
                    FilledButton.icon(
                      onPressed: provider.isLoading
                          ? null
                          : () => _showPatientDialog(null),
                      icon:
                          const Icon(Icons.person_add_alt_1_outlined, size: 19),
                      label: const Text('Thêm bệnh án mới'),
                    )
                  else
                    IconButton.filled(
                      onPressed: provider.isLoading
                          ? null
                          : () => _showPatientDialog(null),
                      tooltip: context.tr('Thêm bệnh án mới'),
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Expanded(
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 306, child: directory),
                          const SizedBox(width: 12),
                          Expanded(child: details),
                        ],
                      )
                    : IndexedStack(
                        index: showDetails ? 1 : 0,
                        sizing: StackFit.expand,
                        children: [directory, details],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PatientDirectory extends StatefulWidget {
  const _PatientDirectory({
    required this.patients,
    required this.selectedId,
    required this.isLoading,
    required this.unavailable,
    required this.onRefresh,
    required this.onSelected,
  });

  final List<Patient> patients;
  final String? selectedId;
  final bool isLoading;
  final bool unavailable;
  final VoidCallback onRefresh;
  final ValueChanged<Patient> onSelected;

  @override
  State<_PatientDirectory> createState() => _PatientDirectoryState();
}

class _PatientDirectoryState extends State<_PatientDirectory> {
  final _search = TextEditingController();

  static final _combiningMark = RegExp(r'[\u0300-\u036f]');
  static final _words = RegExp(r'\s+');
  static final _accentGroups = {
    'a': RegExp('[àáảãạăằắẳẵặâầấẩẫậ]'),
    'e': RegExp('[èéẻẽẹêềếểễệ]'),
    'i': RegExp('[ìíỉĩị]'),
    'o': RegExp('[òóỏõọôồốổỗộơờớởỡợ]'),
    'u': RegExp('[ùúủũụưừứửữự]'),
    'y': RegExp('[ỳýỷỹỵ]'),
    'd': RegExp('đ'),
  };

  static String _searchable(String value) {
    var plain = value.toLowerCase().replaceAll(_combiningMark, '');
    for (final entry in _accentGroups.entries) {
      plain = plain.replaceAll(entry.value, entry.key);
    }
    return plain;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchable(_search.text.trim());
    final terms = query.isEmpty ? const <String>[] : query.split(_words);
    final patients = widget.patients.where((patient) {
      final value = _searchable('${patient.name} ${patient.id}');
      return terms.every(value.contains);
    }).toList()
      ..sort((a, b) {
        final comparison = _searchable(a.name).compareTo(_searchable(b.name));
        return comparison == 0 ? a.id.compareTo(b.id) : comparison;
      });

    return Material(
      color: AppColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 7, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                      '${context.tr('Hồ sơ bệnh nhân')} (${patients.length})',
                      translate: false,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                IconButton(
                  onPressed: widget.isLoading ? null : widget.onRefresh,
                  tooltip: context.tr('Tải lại hồ sơ'),
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.tr('Tìm tên hoặc mã hồ sơ'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: context.tr('Xóa tìm kiếm'),
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
          ),
          const Divider(height: 1),
          if (widget.unavailable)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Không tải được hồ sơ. Hãy thử tải lại.',
                  style: TextStyle(color: AppColors.critical)),
            ),
          Expanded(
            child: widget.isLoading && widget.patients.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : widget.unavailable && widget.patients.isEmpty
                    ? const SizedBox.shrink()
                    : patients.isEmpty
                        ? Center(
                            child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Text(
                                query.isEmpty
                                    ? 'Chưa có bệnh nhân nào'
                                    : 'Không tìm thấy kết quả',
                                textAlign: TextAlign.center),
                          ))
                        : ListView.separated(
                            padding: const EdgeInsets.all(8),
                            itemCount: patients.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 4),
                            itemBuilder: (context, index) {
                              final patient = patients[index];
                              final selected = patient.id == widget.selectedId;
                              return ListTile(
                                selected: selected,
                                selectedTileColor:
                                    AppColors.accent.withValues(alpha: 0.09),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                                leading: const CircleAvatar(
                                  backgroundColor: AppColors.sidebar,
                                  foregroundColor: AppColors.accent,
                                  child: Icon(Icons.person_outline, size: 20),
                                ),
                                title: Text(patient.name,
                                    translate: false,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600)),
                                trailing:
                                    const Icon(Icons.chevron_right, size: 18),
                                onTap: widget.isLoading
                                    ? null
                                    : () => widget.onSelected(patient),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

class AddPatientDialog extends StatefulWidget {
  const AddPatientDialog({super.key, this.patient});

  final Patient? patient;

  @override
  State<AddPatientDialog> createState() => AddPatientDialogState();
}

class AddPatientDialogState extends State<AddPatientDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _ageController;
  late final TextEditingController _heightController;
  late final TextEditingController _weightController;
  late final TextEditingController _leftLegController;
  late final TextEditingController _rightLegController;
  late final TextEditingController _conditionController;
  late final TextEditingController _goalsController;

  LegSide _healthyLeg = LegSide.left;
  LegSide _prostheticLeg = LegSide.right;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final patient = widget.patient;
    _nameController = TextEditingController(text: patient?.name);
    _ageController = TextEditingController(text: patient?.age.toString());
    _heightController =
        TextEditingController(text: patient?.heightCm.toString());
    _weightController =
        TextEditingController(text: patient?.weightKg.toString());
    _leftLegController =
        TextEditingController(text: patient?.leftLegLengthCm?.toString());
    _rightLegController =
        TextEditingController(text: patient?.rightLegLengthCm?.toString());
    _conditionController = TextEditingController(text: patient?.injuryHistory);
    _goalsController = TextEditingController(text: patient?.treatmentGoals);
    _healthyLeg = patient?.healthyLeg ?? LegSide.left;
    _prostheticLeg = patient?.prostheticLeg ?? LegSide.right;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _ageController.dispose();
    _heightController.dispose();
    _weightController.dispose();
    _leftLegController.dispose();
    _rightLegController.dispose();
    _conditionController.dispose();
    _goalsController.dispose();
    super.dispose();
  }

  Future<void> _submitForm(BuildContext context) async {
    if (_isSubmitting || !_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _isSubmitting = true);

    final name = _nameController.text.trim();
    final age = int.parse(_ageController.text.trim());
    final height = double.parse(_heightController.text.trim());
    final weight = double.parse(_weightController.text.trim());
    final leftLegLength = double.tryParse(_leftLegController.text.trim());
    final rightLegLength = double.tryParse(_rightLegController.text.trim());
    final condition = _conditionController.text.trim();
    final goals = _goalsController.text.trim();
    final patient = widget.patient;

    try {
      final provider = context.read<SessionProvider>();
      if (patient == null) {
        await provider.createPatient(
          name,
          age,
          height,
          weight,
          _healthyLeg,
          _prostheticLeg,
          leftLegLengthCm: leftLegLength,
          rightLegLengthCm: rightLegLength,
          injuryHistory: condition,
          treatmentGoals: goals,
        );
      } else {
        final saved = await provider.updatePatientDetails(
          patient.id,
          name,
          age,
          height,
          weight,
          leftLegLength,
          rightLegLength,
          _healthyLeg,
          _prostheticLeg,
          condition,
          goals,
        );
        if (!saved) throw StateError('Patient update failed');
      }

      if (!context.mounted) return;
      AppAlert.show(
        context,
        patient == null
            ? 'Tạo hồ sơ bệnh án thành công!'
            : 'Đã cập nhật hồ sơ.',
        tone: AppAlertTone.success,
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (context.mounted) {
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: AppColors.panel,
            title: const Text('Lỗi kết nối'),
            content: const Text(
              'Không lưu được hồ sơ. Hãy thử lại.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('ĐÓNG',
                    style: TextStyle(color: AppColors.accent)),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.patient != null;
    return AlertDialog(
      backgroundColor: AppColors.panel,
      title: Text(editing ? 'Chỉnh sửa hồ sơ' : 'Thêm bệnh án mới',
          style: const TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 450,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Họ và tên bệnh nhân *',
                    hintText: 'Nhập họ tên đầy đủ',
                  ).localized(context),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return context.tr('Họ tên không được để trống');
                    }
                    if (val.trim().runes.length > 120) {
                      return context.tr('Họ tên tối đa 120 ký tự');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _ageController,
                        decoration: const InputDecoration(
                          labelText: 'Tuổi *',
                          hintText: 'VD: 45',
                        ).localized(context),
                        keyboardType: TextInputType.number,
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return context.tr('Yêu cầu nhập tuổi');
                          }
                          final parsed = int.tryParse(val.trim());
                          if (parsed == null || parsed <= 0 || parsed > 120) {
                            return context.tr('Tuổi từ 1 - 120');
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: TextFormField(
                        controller: _heightController,
                        decoration: const InputDecoration(
                          labelText: 'Chiều cao (cm) *',
                          hintText: 'VD: 172.5',
                        ).localized(context),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return context.tr('Yêu cầu nhập chiều cao');
                          }
                          final parsed = double.tryParse(val.trim());
                          if (parsed == null ||
                              !parsed.isFinite ||
                              parsed < 80 ||
                              parsed > 230) {
                            return context.tr('Chiều cao từ 80 đến 230 cm');
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _weightController,
                  decoration: const InputDecoration(
                    labelText: 'Cân nặng (kg) *',
                    hintText: 'VD: 64.0',
                  ).localized(context),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return context.tr('Yêu cầu nhập cân nặng');
                    }
                    final parsed = double.tryParse(val.trim());
                    if (parsed == null ||
                        !parsed.isFinite ||
                        parsed < 15 ||
                        parsed > 350) {
                      return context.tr('Cân nặng từ 15 đến 350 kg');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                const Text(
                  'Số đo dùng để hiệu chuẩn camera',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _leftLegController,
                        decoration: const InputDecoration(
                          labelText: 'Dài chân trái (cm) *',
                          hintText: 'Hông đến mắt cá',
                        )
                            .copyWith(
                                labelText:
                                    editing ? 'Dài chân trái (cm)' : null)
                            .localized(context),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        validator: _validateLegLength,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: TextFormField(
                        controller: _rightLegController,
                        decoration: const InputDecoration(
                          labelText: 'Dài chân phải (cm) *',
                          hintText: 'Hông đến mắt cá',
                        )
                            .copyWith(
                                labelText:
                                    editing ? 'Dài chân phải (cm)' : null)
                            .localized(context),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        validator: _validateLegLength,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 12),

                // Dropdown chân lành sinh học
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Chân lành sinh học:',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 12),
                    DropdownButton<LegSide>(
                      value: _healthyLeg,
                      dropdownColor: AppColors.panel,
                      items: const [
                        DropdownMenuItem(
                            value: LegSide.left, child: Text('Trái (Left)')),
                        DropdownMenuItem(
                            value: LegSide.right, child: Text('Phải (Right)')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            _healthyLeg = val;
                            _prostheticLeg = val == LegSide.left
                                ? LegSide.right
                                : LegSide.left;
                          });
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Chân giả lắp đặt:',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 12),
                    DropdownButton<LegSide>(
                      value: _prostheticLeg,
                      dropdownColor: AppColors.panel,
                      items: const [
                        DropdownMenuItem(
                            value: LegSide.left, child: Text('Trái (Left)')),
                        DropdownMenuItem(
                            value: LegSide.right, child: Text('Phải (Right)')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            _prostheticLeg = val;
                            _healthyLeg = val == LegSide.left
                                ? LegSide.right
                                : LegSide.left;
                          });
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('patient-condition-input'),
                  controller: _conditionController,
                  decoration: const InputDecoration(
                    labelText: 'Tình trạng và tiền sử',
                    alignLabelWithHint: true,
                  ).localized(context),
                  minLines: 2,
                  maxLines: 4,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _goalsController,
                  decoration: const InputDecoration(
                    labelText: 'Mục tiêu phục hồi',
                    alignLabelWithHint: true,
                  ).localized(context),
                  minLines: 2,
                  maxLines: 4,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('HỦY BỎ',
              style: TextStyle(color: AppColors.textSecondary)),
        ),
        _isSubmitting
            ? const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                ),
                onPressed: () => _submitForm(context),
                child: Text(editing ? 'Lưu thay đổi' : 'TẠO BỆNH ÁN'),
              ),
      ],
    );
  }

  String? _validateLegLength(String? value) {
    if (value == null || value.trim().isEmpty) {
      return widget.patient == null ? context.tr('Yêu cầu nhập số đo') : null;
    }
    final parsed = double.tryParse(value.trim());
    if (parsed == null || !parsed.isFinite || parsed < 20 || parsed > 150) {
      return context.tr('Chiều dài 20 - 150 cm');
    }
    return null;
  }
}
