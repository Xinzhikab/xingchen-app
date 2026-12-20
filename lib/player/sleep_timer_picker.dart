import 'package:flutter/material.dart';

typedef SleepChoice = ({int minutes, bool afterEpisode});

class SleepTimerPicker extends StatefulWidget {
  const SleepTimerPicker({
    super.key,
    required this.until,
    required this.afterEpisode,
    required this.onPick,
  });
  final DateTime? until;
  final bool afterEpisode;
  final ValueChanged<SleepChoice> onPick;

  @override
  State<SleepTimerPicker> createState() => _SleepTimerPickerState();
}

class _SleepTimerPickerState extends State<SleepTimerPicker> {
  final _minutes = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _minutes.text.trim();
    final n = int.tryParse(raw, radix: 10);
    if (n == null || n < 1 || n > 180 || !RegExp(r'^[0-9]+$').hasMatch(raw)) {
      setState(() => _error = '请输入 1 至 180 的整数');
      return;
    }
    widget.onPick((minutes: n, afterEpisode: false));
  }

  @override
  Widget build(BuildContext context) {
    final until = widget.until;
    Widget option(String label, int minutes, {bool episode = false}) {
      final selected =
          minutes == 0 && until == null && widget.afterEpisode == episode;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        selected: selected,
        trailing: selected ? const Icon(Icons.check_rounded) : null,
        onTap: () => widget.onPick((minutes: minutes, afterEpisode: episode)),
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('定时关闭', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              until == null
                  ? '到时会请求全房同步暂停。'
                  : '已设定在 ${TimeOfDay.fromDateTime(until).format(context)} 请求全房同步暂停。',
            ),
            option('关闭定时', 0),
            option('播完本集后暂停', 0, episode: true),
            const SizedBox(height: 8),
            TextField(
              controller: _minutes,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: '自定义分钟',
                hintText: '1–180',
                errorText: _error,
                errorMaxLines: 3,
                suffixIcon: TextButton(
                  onPressed: _submit,
                  child: const Text('设定'),
                ),
              ),
            ),
            for (final n in [15, 30, 45, 60, 90]) option('$n 分钟后暂停', n),
          ],
        ),
      ),
    );
  }
}
