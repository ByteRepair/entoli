import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/todo.dart";
import "package:entoli_app/ui/chat/widgets/strip_frame.dart";
import "package:entoli_app/ui/chat/widgets/todo_strip.dart";

import "../harness.dart";

class _TodoHost extends StatefulWidget {
  const _TodoHost(this.list);

  final TodoList? list;

  @override
  State<_TodoHost> createState() => _TodoHostState();
}

class _TodoHostState extends State<_TodoHost> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TodoStrip(
      list: widget.list,
      open: _open,
      onToggle: () => setState(() => _open = !_open),
    ),
  );
}

void main() {
  const list = TodoList([
    TodoItem("Read the parser", TodoStatus.completed),
    TodoItem("Fix the header", TodoStatus.inProgress),
    TodoItem("Run the tests", TodoStatus.pending),
  ]);

  testWidgets("the strip says how far the list is and opens to every task", (
    tester,
  ) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    await app.pump(tester, const _TodoHost(list));

    expect(find.text("1/3  "), findsOneWidget);
    expect(find.text("Fix the header"), findsOneWidget);
    expect(find.text("Run the tests"), findsNothing);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pump();
    expect(find.text("Read the parser"), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("Read the parser"), findsOneWidget);
    expect(find.text("Run the tests"), findsOneWidget);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pump();
    expect(find.text("Read the parser"), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("Read the parser"), findsNothing);
  });

  testWidgets("a long list shows six rows and scrolls the rest", (
    tester,
  ) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    final long = TodoList([
      for (var i = 0; i < 20; i++) TodoItem("Task $i", TodoStatus.pending),
    ]);
    await app.pump(tester, _TodoHost(long));
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    final body = find.descendant(
      of: find.byType(TodoStrip),
      matching: find.byType(SingleChildScrollView),
    );
    final row = find
        .ancestor(of: find.text("Task 0"), matching: find.byType(Padding))
        .first;
    final rowHeight = tester.getSize(row).height;
    expect(
      tester.getSize(body).height,
      closeTo(stripBodyRows * rowHeight, 0.5),
    );
    expect(find.text("Task 19").hitTestable(), findsNothing);

    await tester.drag(body, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text("Task 19").hitTestable(), findsOneWidget);
  });

  testWidgets("six tasks fit without scrolling", (tester) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    final six = TodoList([
      for (var i = 0; i < stripBodyRows; i++)
        TodoItem("Task $i", TodoStatus.pending),
    ]);
    await app.pump(tester, _TodoHost(six));
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TodoStrip),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.maxScrollExtent, 0);
    expect(find.text("Task 5").hitTestable(), findsOneWidget);
  });

  testWidgets("no list draws nothing", (tester) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    await app.pump(tester, const _TodoHost(null));

    expect(find.byIcon(Icons.checklist), findsNothing);
  });
}
