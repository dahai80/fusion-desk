import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChannels.textInput.setMethodCallHandler((call) async {
    if (call.method == 'TextInputClient.updateEditingStateWithDeltas') {
      final encoded = call.arguments[1] as Map<dynamic, dynamic>;
      final deltas = encoded['deltas'] as List<dynamic>;
      for (final delta in deltas.cast<Map<dynamic, dynamic>>()) {
        debugPrint(
          'simulator: comparison delta oldLength=${(delta['oldText'] as String).length}; '
          'composingBase=${delta['composingBase']}; composingExtent=${delta['composingExtent']}',
        );
      }
    }
  });
  debugPrint('simulator: standalone TextField comparison; no remote session');
  final controller = TextEditingController();
  controller.addListener(() {
    final value = controller.value;
    debugPrint(
      'simulator: comparison length=${value.text.length}; '
      'composing=${value.composing.isValid && !value.composing.isCollapsed}',
    );
  });
  final chineseController = TextEditingController();
  chineseController.addListener(() {
    final value = chineseController.value;
    debugPrint(
      'simulator: chinese comparison length=${value.text.length}; '
      'composing=${value.composing.isValid && !value.composing.isCollapsed}',
    );
  });
  runApp(
    MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('IME comparison')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TextField(
                key: const Key('simulator.comparisonField'),
                controller: controller,
                keyboardType: TextInputType.text,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: 'Keyboard comparison'),
              ),
              TextField(
                key: const Key('simulator.chineseComparisonField'),
                controller: chineseController,
                keyboardType: TextInputType.text,
                decoration: const InputDecoration(labelText: 'Chinese comparison'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
