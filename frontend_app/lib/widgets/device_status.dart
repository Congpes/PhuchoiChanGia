import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart' hide Text;
import 'package:http/http.dart' as http;
import '../l10n/localized_text.dart';

class DeviceStatus extends StatefulWidget {
  const DeviceStatus({super.key, this.compact = false});
  final bool compact;
  @override
  State<DeviceStatus> createState() => _DeviceStatusState();
}

class _DeviceStatusState extends State<DeviceStatus> {
  Timer? refresh;
  Map? ports;
  bool fetching = false;
  @override
  void initState() {
    super.initState();
    poll();
    refresh = Timer.periodic(const Duration(seconds: 2), (_) => poll());
  }

  @override
  void dispose() {
    refresh?.cancel();
    super.dispose();
  }

  Future<void> poll() async {
    if (fetching) return;
    fetching = true;
    Map? result;
    try {
      final response = await http
          .get(Uri.parse('http://127.0.0.1:8000/fsr/serial-status'))
          .timeout(const Duration(seconds: 2));
      if (response.statusCode == 200) {
        result = jsonDecode(response.body)['portStatus'] as Map?;
      }
    } catch (_) {
      result = null;
    }
    fetching = false;
    if (mounted) setState(() => ports = result);
  }

  Widget foot(String side) {
    final label = side == 'left' ? 'Lót trái' : 'Lót phải';
    final foot = ports?.values
        .whereType<Map>()
        .where((e) => e['side'] == side)
        .firstOrNull;
    final online = foot?['connected'] == true && foot?['dataFresh'] == true;
    final gap = foot?['dataGapSeconds'];
    final status = ports == null
        ? 'chưa rõ'
        : online
            ? 'đang nhận'
            : foot == null
                ? 'chưa thấy'
                : gap is num
                    ? 'gián đoạn ${gap.toStringAsFixed(1)} s'
                    : 'ngắt';
    return Text('$label: $status',
        style: TextStyle(
            fontSize: widget.compact ? 11 : 14,
            fontWeight: FontWeight.w600,
            color: online ? const Color(0xff00695c) : const Color(0xff945007)));
  }

  @override
  Widget build(BuildContext context) {
    final summary = Wrap(spacing: 16, children: [foot('left'), foot('right')]);
    if (widget.compact) return summary;
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Thiết bị · Bluetooth FSR',
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
      const SizedBox(height: 16),
      summary,
      const SizedBox(height: 16),
      const Text(
          'Khung dồn đã nằm trong số khung thô. Khoảng chờ nhận không phải tỷ lệ mất Bluetooth.'),
      if (ports == null)
        const ListTile(title: Text('Chưa đọc được trạng thái từ backend.')),
      if (ports?.isEmpty == true)
        const ListTile(
            title: Text('Chưa có cổng. Kiểm tra kết nối tại Chuẩn bị.')),
      for (final e in ports?.entries ?? <MapEntry>[])
        Card(
            child: ExpansionTile(
                initiallyExpanded: true,
                title: Text(
                    '${e.key} · ${e.value["side"] ?? "chưa rõ bên"} · ${e.value["state"] ?? "—"}'),
                children: [
              for (final f in const {
                'rawFrameCount': 'Khung thô',
                'batchedFrameCount': 'Khung dồn',
                'syncAcceptedCount': 'Đồng bộ nhận',
                'syncExcludedCount': 'Loại khi đồng bộ',
                'processingErrorCount': 'Lỗi xử lý',
                'frameGapCount': 'Khoảng chờ >100 ms',
                'reconnectCount': 'Nối lại',
                'lastDisconnectReason': 'Lý do ngắt',
                'error': 'Lỗi gần nhất'
              }.entries)
                ListTile(
                    dense: true,
                    title: Text(f.value),
                    subtitle: Text('${e.value[f.key] ?? "—"}')),
            ])),
    ]);
  }
}
