import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/finance_repository.dart';
import '../../data/models/account.dart';
import '../../state/providers.dart';
import '../goals/goals_page.dart';
import '../icons.dart';
import '../motion.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/txn_tile.dart';
import 'account_form_page.dart';

/// Every account with its balance, grouped by kind, and net worth on top.
class AccountsPage extends ConsumerWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookups = ref.watch(lookupsProvider);
    final balances = ref.watch(balancesProvider);
    final worth = ref.watch(netWorthProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Accounts')),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add account',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AccountFormPage())),
        child: const AppIcon(AppIcons.add),
      ),
      body: AsyncBody(
        value: lookups,
        builder: (l) => AsyncBody(
          value: balances,
          builder: (b) {
            final accounts = l.activeAccounts;
            final noOpening = accounts.every((a) => a.openingBalance == 0);
            return ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                worth.maybeWhen(
                  data: (w) => _NetWorthHeader(worth: w),
                  orElse: () => const SizedBox(height: 140),
                ),
                if (noOpening)
                  const Card(
                    margin: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: ListTile(
                      leading: AppIcon(AppIcons.info),
                      title: Text('Set opening balances'),
                      subtitle: Text(
                        'Tap each account and enter what it held on the day you started. '
                        'Without it, balances only show the change since then.',
                      ),
                    ),
                  ),
                const _GoalsSummary(),
                const SizedBox(height: 8),
                for (final kind in AccountKind.values)
                  for (final a in accounts.where((a) => a.kind == kind))
                    _AccountTile(account: a, balance: b[a.id] ?? 0),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// How much is set aside toward savings goals, leading to them. Hidden
/// until there is a goal, so it never adds clutter for nothing.
class _GoalsSummary extends ConsumerWidget {
  const _GoalsSummary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = ref.watch(goalsProvider).value ?? const [];
    final saved = goals.fold<int>(0, (sum, g) => sum + g.saved);
    final target = goals.fold<int>(0, (sum, g) => sum + g.goal.target);
    return AnimatedSize(
      duration: Motion.of(context, Motion.medium),
      curve: Motion.curve,
      child: goals.isEmpty
          ? const SizedBox(width: double.infinity)
          : Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: const AppIcon(AppIcons.goal),
                title: const Text('Savings goals'),
                subtitle: Text(
                  '${formatMoney(saved)} set aside of ${formatMoney(target)}, '
                  'in ${goals.length} ${goals.length == 1 ? 'goal' : 'goals'}',
                ),
                trailing: const AppIcon(AppIcons.next, size: 20),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GoalsPage())),
              ),
            ),
    );
  }
}

class _NetWorthHeader extends StatelessWidget {
  const _NetWorthHeader({required this.worth});
  final NetWorth worth;

  /// The teal of the report header, in light and dark alike.
  static const _top = Color(0xFF00796B);
  static const _bottom = Color(0xFF004D40);

  /// Owed money, light enough to read on the teal.
  static const _owed = Color(0xFFFFB4AB);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const soft = Color(0xCCFFFFFF);
    Widget cell(String label, int value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium?.copyWith(color: soft)),
          const SizedBox(height: 2),
          AnimatedMoney(
            value,
            style: theme.textTheme.titleMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(colors: [_top, _bottom], begin: Alignment.topLeft, end: Alignment.bottomRight),
        boxShadow: [BoxShadow(color: _bottom.withValues(alpha: 0.25), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NET WORTH',
            style: theme.textTheme.labelMedium?.copyWith(color: soft, letterSpacing: 1.2, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          FittedBox(
            child: AnimatedMoney(
              worth.net,
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
          const SizedBox(height: 14),
          Container(height: 1, color: const Color(0x33FFFFFF)),
          const SizedBox(height: 12),
          Row(
            children: [
              cell('Assets', worth.assets, Colors.white),
              cell('Liabilities', worth.liabilities, worth.liabilities > 0 ? _owed : Colors.white),
            ],
          ),
        ],
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({required this.account, required this.balance});
  final Account account;
  final int balance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = <String>[if (account.kind.label.toLowerCase() != account.name.toLowerCase()) account.kind.label];
    final String value;
    Color? color;
    if (account.kind == AccountKind.creditCard) {
      final owed = balance < 0 ? -balance : 0;
      value = owed > 0 ? '${formatMoney(owed)} due' : formatMoney(balance);
      if (owed > 0) color = MoneyColors.expense(context);
      if (account.creditLimit != null) details.add('${formatMoney(account.creditLimit! - owed)} available');
    } else {
      value = formatMoney(balance);
      if (balance < 0) color = MoneyColors.expense(context);
      if (account.kind == AccountKind.receivable) {
        details
          ..clear()
          ..add('Others owe you');
      }
    }
    final icon = switch (account.kind) {
      AccountKind.cash => AppIcons.cash,
      AccountKind.bank => AppIcons.bank,
      AccountKind.wallet => AppIcons.wallet,
      AccountKind.creditCard => AppIcons.creditCard,
      AccountKind.receivable => AppIcons.lent,
    };
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.secondaryContainer,
        foregroundColor: theme.colorScheme.onSecondaryContainer,
        child: AppIcon(icon, size: 20),
      ),
      title: Text(account.name),
      subtitle: details.isEmpty ? null : Text(details.join(' · ')),
      trailing: Text(value, style: theme.textTheme.titleSmall?.copyWith(color: color)),
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => AccountDetailPage(accountId: account.id!))),
    );
  }
}

/// Balance and history of one account.
class AccountDetailPage extends ConsumerWidget {
  const AccountDetailPage({super.key, required this.accountId});
  final int accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookups = ref.watch(lookupsProvider);
    final balances = ref.watch(balancesProvider);
    final txnsValue = ref.watch(accountTxnsProvider(accountId));
    final account = lookups.asData?.value.accountById[accountId];
    return Scaffold(
      appBar: AppBar(
        title: Text(account?.name ?? ''),
        actions: [
          if (account != null)
            IconButton(
              tooltip: 'Edit account',
              icon: const AppIcon(AppIcons.edit),
              onPressed: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => AccountFormPage(existing: account))),
            ),
        ],
      ),
      body: AsyncBody(
        value: txnsValue,
        builder: (txns) {
          final l = lookups.asData?.value;
          if (l == null || account == null) return const AppLoader();
          final balance = balances.asData?.value[accountId] ?? 0;
          return ListView(
            children: [
              ListTile(
                title: const Text('Balance'),
                subtitle: Text('Opening balance ${formatMoney(account.openingBalance)}'),
                trailing: AnimatedMoney(
                  balance,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(color: MoneyColors.forSigned(context, balance)),
                ),
              ),
              const Divider(),
              if (txns.isEmpty) const EmptyState(icon: AppIcons.history, message: 'No entries in this account yet.'),
              for (final t in txns) TxnTile(txn: t, lookups: l, showDate: true),
            ],
          );
        },
      ),
    );
  }
}
