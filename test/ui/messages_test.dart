import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/ui/widgets/messages.dart';

void main() {
  late ProviderContainer container;
  late Messages messages;
  List<String> texts() => [for (final m in container.read(messagesProvider)) m.text];

  setUp(() {
    container = ProviderContainer();
    messages = container.read(messagesProvider.notifier);
  });
  tearDown(() => container.dispose());

  test('removals queue in order; a notice comes next, and replaces an older notice', () {
    messages.show('Added');
    messages.showRemoved('A', onUndo: () async {});
    messages.showRemoved('B', onUndo: () async {});
    expect(texts(), ['Removed A', 'Removed B'], reason: 'the notice on screen gives way');
    messages.show('One');
    messages.show('Two');
    expect(texts(), ['Removed A', 'Two', 'Removed B']);
    messages.dismiss(container.read(messagesProvider).first);
    messages.show('Three');
    expect(texts(), ['Three', 'Removed B']);
  });

  test('Undo runs once, however often it is tapped', () async {
    var undone = 0;
    messages.showRemoved('A', onUndo: () async => undone++);
    final m = container.read(messagesProvider).single;
    await Future.wait([messages.undo(m), messages.undo(m)]);
    expect(undone, 1);
    expect(texts(), isEmpty);
  });

  test('an Undo that fails says so', () async {
    messages.showRemoved('A', onUndo: () async => throw StateError('collection is gone'));
    await messages.undo(container.read(messagesProvider).single);
    expect(texts().single, contains('Could not undo'));
  });
}
