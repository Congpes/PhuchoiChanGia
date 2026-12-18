import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

class DataSourceInfoPanel extends StatelessWidget {
  const DataSourceInfoPanel({
    super.key,
    required this.sourceRows,
    required this.diagnosticRows,
  });

  final List<Widget> sourceRows;
  final List<Widget> diagnosticRows;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      color: AppColors.panel,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('Thông tin'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            _section(context.tr('Nguồn dữ liệu'), sourceRows),
            if (diagnosticRows.isNotEmpty) ...[
              const SizedBox(height: 18),
              _section(context.tr('Chất lượng và đồng bộ'), diagnosticRows),
            ],
          ],
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> rows) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 8),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: DefaultTextStyle.merge(
              style:
                  const TextStyle(fontSize: 13, color: AppColors.textPrimary),
              child: row,
            ),
          ),
      ],
    );
  }
}
