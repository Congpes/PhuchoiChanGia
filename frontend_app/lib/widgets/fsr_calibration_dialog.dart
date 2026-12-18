import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class FsrCalibrationDialog extends StatefulWidget {
  const FsrCalibrationDialog({super.key, required this.sessionId});
  final String? sessionId;

  @override
  State<FsrCalibrationDialog> createState() => _FsrCalibrationDialogState();
}

class _FsrCalibrationDialogState extends State<FsrCalibrationDialog> {
  static const base = 'http://127.0.0.1:8000/fsr/calibration';
  final selection = <String, String>{};
  final feedback = <String, String>{};
  Map? status;
  String? loadError, pending;
  bool fetching = false;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    if (fetching || pending != null) return;
    fetching = true;
    try {
      final uri = Uri.parse(base)
          .replace(queryParameters: {'session_id': widget.sessionId ?? ''});
      final res = await http.get(uri).timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) {
        throw FormatException(res.statusCode == 404
            ? 'Hãy mở lại backend bản có hiệu chuẩn FSR.'
            : 'Chưa đọc được trạng thái FSR.');
      }
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map;
      if (mounted && pending == null) {
        setState(() {
          final feet = data['feet'] as Map;
          for (final side in ['left', 'right']) {
            if (status?['feet']?[side]?['device'] != feet[side]['device'] ||
                status?['feet']?[side]?['stream'] != feet[side]['stream']) {
              selection.remove(side);
              feedback.remove(side);
            }
          }
          status = data;
          loadError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          status = null;
          loadError =
              e is FormatException ? e.message : 'Không kết nối được backend.';
        });
      }
    } finally {
      fetching = false;
    }
  }

  Future<void> capture(String side, String? profile) async {
    final version = status?['feet']?[side]?['version'];
    setState(() {
      pending = side;
      feedback.remove(side);
    });
    try {
      final res = await http
          .post(Uri.parse('$base/$side'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'sessionId': widget.sessionId,
                'version': version,
                'profile': profile
              }))
          .timeout(const Duration(seconds: 5));
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (res.statusCode != 200 || data['accepted'] != true) {
        throw FormatException(
            data['detail']?.toString() ?? 'Chưa lấy được zero.');
      }
      if (mounted) {
        setState(() => feedback[side] =
            'Đã lưu nền cho phiên này. Có thể đặt chân xuống.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => feedback[side] = e is FormatException
            ? e.message
            : 'Mất phản hồi. Kiểm tra trạng thái trước khi lấy lại.');
      }
    } finally {
      if (mounted) {
        setState(() => pending = null);
        await refresh();
      }
    }
  }

  Widget foot(String side) {
    final data = status!['feet'][side] as Map;
    final name = side == 'left' ? 'trái' : 'phải';
    final active = data['connected'] == true;
    final profiles = (status!['profiles'] as List)
        .whereType<Map>()
        .where((p) => p['side'] == side)
        .toList();
    final current =
        profiles.where((p) => p['id'] == data['profile']).firstOrNull;
    final requested = selection[side] ?? current?['key'] ?? '';
    final choice =
        profiles.any((p) => p['key'] == requested) ? requested as String : '';
    final ready = active &&
        widget.sessionId != null &&
        data['ready'] == true &&
        status!['recording'] != true &&
        pending == null;
    return Padding(
        padding: const EdgeInsets.only(top: 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Chân $name', style: Theme.of(context).textTheme.titleMedium),
          Text(!active
              ? 'Chưa nhận mẫu từ lót.'
              : '${data['device']} · ${data['zero'] == true ? 'Đã zero' : 'Chưa zero'} · ${data['calibratedCells']}/48 ô có hệ số hiệu chuẩn'),
          if (active && data['ready'] != true && data['zero'] != true)
            const Text('Đang chờ đủ mẫu liên tiếp từ lót để lấy zero.'),
          if (active && data['profile'] != null)
            Text('Hồ sơ đang dùng: ${data['profile']}'),
          if (active)
            DropdownButtonFormField<String>(
                key: ValueKey('$side-$choice'),
                initialValue: choice,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Hồ sơ tải chuẩn của đúng chiếc lót'),
                items: [
                  const DropdownMenuItem(
                      value: '', child: Text('Chỉ lấy zero nền')),
                  for (final p in profiles)
                    DropdownMenuItem(
                        value: p['key'] as String,
                        child: Text(p['id'], overflow: TextOverflow.ellipsis))
                ],
                onChanged: pending != null || status!['recording'] == true
                    ? null
                    : (v) => setState(() => selection[side] = v ?? '')),
          if (active && choice.isEmpty)
            const Text('Cần hồ sơ tải chuẩn để tính FSI vùng.'),
          if (active &&
              (data['profileStatus']?.toString().contains('provisional') ==
                      true ||
                  profiles.any((p) =>
                      p['key'] == choice &&
                      p['status'].toString().contains('provisional'))))
            const Text('Hồ sơ sơ bộ, cần đối chiếu bằng tải chuẩn độc lập.'),
          Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                  key: ValueKey('zero-$side'),
                  onPressed: ready
                      ? () => capture(side, choice.isEmpty ? null : choice)
                      : null,
                  icon: const Icon(Icons.adjust),
                  label: Text(pending == side
                      ? 'Đang lấy zero…'
                      : 'Lấy zero chân $name'))),
          if (feedback[side] != null)
            Semantics(liveRegion: true, child: Text(feedback[side]!)),
        ]));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Hiệu chuẩn FSR'),
        scrollable: true,
        content: SizedBox(
            width: 460,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                      'Mang giày như khi đi. Nhấc một chân khỏi sàn ít nhất 1 giây rồi bấm Lấy zero khi chân vẫn đang nhấc. Số đo có thể dao động. Web lấy lực lớn nhất của từng ô trong khoảng 1 giây vừa qua làm nền. Lặp lại cho chân kia.'),
                  if (widget.sessionId == null)
                    const Text('Chọn phiên đánh giá để lưu zero.'),
                  if (loadError != null) Text(loadError!),
                  if (status == null && loadError == null)
                    const LinearProgressIndicator(),
                  if (status != null &&
                      status!['feet']['left']['connected'] != true &&
                      status!['feet']['right']['connected'] != true)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                          'Bật nguồn hai lót, ghép Bluetooth với máy tính rồi bấm CÀI FSR trong tab Chuẩn bị.'),
                    ),
                  if (status?['recording'] == true)
                    const Text(
                        'Đang ghi dữ liệu. Hãy lấy zero trước lượt ghi tiếp theo.'),
                  if (status != null) ...[
                    foot('left'),
                    const Divider(),
                    foot('right')
                  ],
                ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đóng'))
        ],
      );
}
