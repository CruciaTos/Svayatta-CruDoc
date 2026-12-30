import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/features/voice/domain/spoken_task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A Wednesday, ten in the morning.
  final now = DateTime(2026, 12, 30, 10);

  group('a new task', () {
    final cases = <String, (String, DateTime?)>{
      'Add task call the lab.': ('Call the lab', null),
      'add a new task': ('', null),
      'new task': ('', null),
      'create a reminder to pay rent': ('Pay rent', null),
      'remind me to order gloves tomorrow': (
        'Order gloves',
        DateTime(2026, 12, 31, 9),
      ),
      'Remind me tomorrow at 5 to call Asha': (
        'Call Asha',
        DateTime(2026, 12, 31, 17),
      ),
      'please add a to-do pay the Wi-Fi bill on Friday at 11:30 am': (
        'Pay the Wi-Fi bill',
        DateTime(2027, 1, 1, 11, 30),
      ),
      'add task order 5 gloves': ('Order 5 gloves', null),
      'add task call 98765 43210 at 6 pm': (
        'Call 98765 43210',
        DateTime(2026, 12, 30, 18),
      ),
      'remind me in 2 hours to check the autoclave': (
        'Check the autoclave',
        DateTime(2026, 12, 30, 12),
      ),
      'remind me to call the lab at 9 am': (
        'Call the lab',
        DateTime(2026, 12, 31, 9),
      ),
      'add call the plumber to my to do list': ('Call the plumber', null),
      'remind me to send reports on 5th January': (
        'Send reports',
        DateTime(2027, 1, 5, 9),
      ),
      'remind me this evening to lock the store': (
        'Lock the store',
        DateTime(2026, 12, 30, 18),
      ),
      'add task pay the rent today': (
        'Pay the rent',
        DateTime(2026, 12, 30, 11),
      ),
    };
    cases.forEach((said, want) {
      test(said, () {
        final t = readTask(said, now);
        expect(t, isA<SpokenNewTask>());
        final d = (t! as SpokenNewTask).details;
        expect((d.title, d.due), want);
      });
    });

    test('one that repeats', () {
      final d =
          (readTask('remind me every monday to check stock', now)!
                  as SpokenNewTask)
              .details;
      expect(d.title, 'Check stock');
      expect(d.repeat, TodoRepeat.weekly);
      expect(d.due, DateTime(2027, 1, 4, 9));
    });
  });

  group('ticking one off', () {
    const cases = {
      'mark the task call the lab as done': 'Call the lab',
      'mark task call the lab done': 'Call the lab',
      'mark the task done': '',
      'mark the task as done': '',
      'complete the task order gloves': 'Order gloves',
      'mark call the lab task done': 'Call the lab',
      'task pay rent is done': 'Pay rent',
    };
    cases.forEach((said, title) {
      test(said, () {
        final t = readTask(said, now);
        expect(t, isA<SpokenTaskDone>());
        expect((t! as SpokenTaskDone).title, title);
      });
    });
  });

  test('said not to be done, nothing is ticked off', () {
    for (final s in [
      'mark the task order gloves as not done',
      'mark the task order gloves not done yet',
      'mark order gloves task as pending',
      'the task pay rent is not done',
      "don't mark the task order gloves as done",
    ]) {
      expect(readTask(s, now), isA<SpokenTaskKept>(), reason: s);
    }
  });

  test('checking on a task does not tick it off', () {
    for (final s in [
      'check task for Suresh',
      'check the task list',
      'check my to do list',
    ]) {
      expect(readTask(s, now), isNull, reason: s);
    }
    for (final s in [
      'check off the task order gloves',
      'check the task order gloves off',
      'mark the task order gloves as done please',
    ]) {
      final t = readTask(s, now);
      expect((t! as SpokenTaskDone).title, 'Order gloves', reason: s);
    }
  });

  test('next month, "turn on" and "tomorrow\'s"', () {
    (String, DateTime?) read(String s, [DateTime? at]) {
      final d = (readTask(s, at ?? now)! as SpokenNewTask).details;
      return (d.title, d.due);
    }

    expect(read('remind me to order gloves next month'), (
      'Order gloves',
      DateTime(2027, 1, 30, 9),
    ));
    // February is shorter.
    expect(read('add task pay rent next month', DateTime(2027, 1, 31, 10)), (
      'Pay rent',
      DateTime(2027, 2, 28, 9),
    ));
    expect(read('remind me to turn the autoclave on'), (
      'Turn the autoclave on',
      null,
    ));
    expect(read('remind me to turn the autoclave on tomorrow'), (
      'Turn the autoclave on',
      DateTime(2026, 12, 31, 9),
    ));
    expect(read("remind me to print tomorrow's list"), (
      "Print tomorrow's list",
      null,
    ));
  });

  test('another name is not the same task', () {
    const t = Todo(
      id: 'a',
      title: 'Call Suresh about payment',
      createdBy: 'me',
      assignedTo: 'me',
    );
    expect(saidInFull('call Suresh payment', t), isTrue);
    expect(saidInFull('call Ramesh about payment', t), isFalse);
    expect(saidInFull('', t), isFalse);
  });

  test('everything else is left alone', () {
    for (final s in [
      'add patient Riya Shah',
      'add 10 gloves to the inventory',
      'mark Riya as done',
      'remind Riya about tomorrow',
      'send a reminder to Riya',
      'open tasks',
      'show my to do list',
      'book Rahul tomorrow at 5',
      'new invoice',
      'schedule',
      '',
    ]) {
      expect(readTask(s, now), isNull, reason: s);
    }
  });

  test('the task that was meant', () {
    Todo t(String title) =>
        Todo(id: title, title: title, createdBy: 'me', assignedTo: 'me');
    final open = [
      t('Call the lab'),
      t('Call the lab about Riya'),
      t('Order gloves'),
    ];
    List<String> hits(String s) => [
      for (final x in matchTasks(s, open)) x.title,
    ];
    expect(hits('call the lab'), ['Call the lab']);
    expect(hits('lab Riya'), ['Call the lab about Riya']);
    expect(hits('gloves'), ['Order gloves']);
    expect(hits('pay the rent'), isEmpty);
    expect(hits(''), hasLength(3));
  });
}
