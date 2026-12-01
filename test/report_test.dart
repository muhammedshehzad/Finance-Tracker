import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/finance_repository.dart';
import 'package:finance_tracker/data/models/account.dart';
import 'package:finance_tracker/data/models/txn.dart';
import 'package:finance_tracker/services/report/report_data.dart';
import 'package:finance_tracker/services/report/report_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

ReportFonts fontsFromDisk() => ReportFonts.fromBytes({
  for (final n in ReportFonts.names) n: ByteData.sublistView(File('assets/fonts/$n.ttf').readAsBytesSync()),
});

void main() {
  sqfliteFfiInit();
  late FinanceRepository repo;
  late Directory dir;
  late int bank, card, food, rent, salary;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('report');
    repo = FinanceRepository(await AppDatabase.open(factory: databaseFactoryFfi, path: '${dir.path}/t.db'));
    final accounts = {for (final a in await repo.accounts()) a.kind: a.id!};
    bank = accounts[AccountKind.bank]!;
    card = accounts[AccountKind.creditCard]!;
    final cats = {for (final c in await repo.categories()) c.name: c.id!};
    food = cats['Food']!;
    rent = cats['Rent']!;
    salary = cats['Salary']!;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> add(TxnType type, int rupees, DateTime date, {int? category, String note = '', int? to}) => repo.saveTxn(
    Txn(
      type: type,
      amount: rupees * 100,
      date: date,
      accountId: bank,
      categoryId: category,
      toAccountId: to,
      note: note,
    ),
  );

  test('a month adds up, splits by category, compares with the month before', () async {
    await add(TxnType.income, 50000, DateTime(2026, 11, 1, 10), category: salary, note: 'Salary');
    await add(TxnType.expense, 15000, DateTime(2026, 11, 2), category: rent, note: 'Room rent');
    await add(TxnType.expense, 300, DateTime(2026, 11, 5), category: food, note: 'Lunch');
    await add(TxnType.expense, 700, DateTime(2026, 11, 30, 21), category: food, note: 'Dinner');
    await add(TxnType.transfer, 8000, DateTime(2026, 11, 10), to: card, note: 'Card bill');
    await add(TxnType.expense, 20000, DateTime(2026, 10, 2), category: rent);
    await add(TxnType.expense, 999, DateTime(2026, 12, 1), category: food, note: 'next month');

    final r = await ReportData.build(repo, ReportPeriod.month(DateTime(2026, 11)), now: DateTime(2026, 12, 1));
    expect(r.income, 5000000);
    expect(r.expense, 1600000);
    expect(r.net, 3400000);
    expect(r.savingsRate, closeTo(0.68, 0.001));
    expect(r.rows, hasLength(5), reason: 'transfer listed, other months left out');
    expect(r.transferCount, 1);
    expect(r.rows.first.title, 'Salary');
    expect(r.rows.singleWhere((x) => x.type == TxnType.transfer).category, 'Transfer');
    expect(r.expenseByCategory.map((c) => c.name), ['Rent', 'Food']);
    expect(r.expenseByCategory.last.count, 2);
    expect(r.expenseByCategory.first.share, closeTo(15000 / 16000, 1e-9));
    expect(r.trend, hasLength(30));
    expect(r.trend.last.expense, 70000, reason: 'a late-evening entry lands on its own day');
    expect(r.expenseChange, closeTo(-0.2, 1e-9));
    expect(r.previousLabel, 'in October');
    expect(r.dailyAverage, 1600000 ~/ 30);
    expect(r.topExpenses(2).map((x) => x.title), ['Room rent', 'Dinner']);
  });

  test('periods name themselves and know the one before', () {
    final m = ReportPeriod.month(DateTime(2026, 1, 15));
    expect(m.title, 'January 2026');
    expect(m.previous.title, 'December 2025');
    expect(m.days, 31);
    final y = ReportPeriod.year(2026);
    expect(y.previous.start, DateTime(2025));
    final range = ReportPeriod.range(DateTime(2026, 11, 1), DateTime(2026, 11, 15));
    expect(range.days, 15);
    expect(range.title, '1 Nov – 15 Nov 2026');
    expect(range.previous.start, DateTime(2026, 10, 17));
    expect(range.previous.end, DateTime(2026, 11, 1));
    expect(range.fileStem, '1-Nov-15-Nov-2026');
  });

  test('a month still running is compared with the same days of the month before', () async {
    await add(TxnType.expense, 1000, DateTime(2026, 11, 3), category: food);
    await add(TxnType.expense, 9000, DateTime(2026, 11, 20), category: rent);
    await add(TxnType.expense, 500, DateTime(2026, 12, 2), category: food);
    final r = await ReportData.build(repo, ReportPeriod.month(DateTime(2026, 12)), now: DateTime(2026, 12, 5, 18));
    expect(r.previousPartial, isTrue);
    expect(r.previous.expense, 100000, reason: 'only 1 to 5 November');
    expect(r.expenseChange, closeTo(-0.5, 1e-9));
    expect(r.previousLabel, 'by this point in November');
  });

  test('a year groups the trend by month', () async {
    await add(TxnType.expense, 100, DateTime(2026, 3, 9), category: food);
    final r = await ReportData.build(repo, ReportPeriod.year(2026), now: DateTime(2027, 1, 2));
    expect(r.trendUnit, 'month');
    expect(r.trend, hasLength(12));
    expect(r.trend[2].expense, 10000);
  });

  test('the PDF is built, runs over several pages and keeps Latin text only', () async {
    await add(TxnType.income, 50000, DateTime(2026, 11, 1, 10), category: salary, note: 'Salary');
    for (var i = 0; i < 120; i++) {
      await add(
        TxnType.expense,
        50 + i * 13,
        DateTime(2026, 11, 1 + i % 30, 12),
        category: i.isEven ? food : rent,
        note: 'Entry $i 🍔',
      );
    }
    final r = await ReportData.build(repo, ReportPeriod.month(DateTime(2026, 11)), now: DateTime(2026, 12, 1));
    final bytes = await buildReportPdf(r, fontsFromDisk());
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    final pages = RegExp(r'/Type\s*/Page[^s]').allMatches(latin1.decode(bytes)).length;
    expect(pages, greaterThan(2));
    final out = Platform.environment['REPORT_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  test('an empty period still makes a PDF', () async {
    final r = await ReportData.build(repo, ReportPeriod.month(DateTime(2026, 11)), now: DateTime(2026, 12, 1));
    expect(r.isEmpty, isTrue);
    final bytes = await buildReportPdf(r, fontsFromDisk());
    expect(bytes.length, greaterThan(1000));
  });

  test('pdfSafe drops what the fonts cannot draw', () {
    expect(pdfSafe('Lunch 🍔 at  Café'), 'Lunch at Café');
    expect(pdfSafe('ചായ'), '');
    expect(pdfSafe('₹450 → card'), '₹450 → card');
  });
}
