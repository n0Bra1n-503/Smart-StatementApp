import 'dart:typed_data';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

part 'onboarding.dart';
part 'statement_review.dart';

const local = MethodChannel('smartstatement/local');
const ink = Color(0xff142b32);
const green = Color(0xff176547);
const red = Color(0xffa53539);
const muted = Color(0xff59716a);
const paper = Color(0xfff4f7f6);
const outline = Color(0xffdfe8e4);
const mint = Color(0xffe1f2ea);
const rose = Color(0xfffaecea);
const amountFeatures = [FontFeature.tabularFigures()];

enum Bank {
  saras('Saraswat', Icons.account_balance_outlined),
  indus('IndusInd', Icons.account_balance_wallet_outlined),
  axis('Axis Bank', Icons.account_balance_rounded);

  const Bank(this.label, this.icon);
  final String label;
  final IconData icon;
}

String money(int paise, {bool signed = false}) {
  final digits = (paise.abs() ~/ 100).toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    if (i > 0 && (remaining == 3 || (remaining > 3 && remaining.isOdd))) {
      grouped.write(',');
    }
    grouped.write(digits[i]);
  }
  final sign = paise < 0 ? '−' : (signed && paise > 0 ? '+' : '');
  return '$sign₹$grouped.${(paise.abs() % 100).toString().padLeft(2, '0')}';
}

String dateLabel(DateTime day, {bool year = true}) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${day.day} ${months[day.month - 1]}${year ? ' ${day.year}' : ''}';
}

class Statement {
  Statement(Map<Object?, Object?> data)
    : id = data['id'] as String,
      bank = Bank.values.byName(data['bank'] as String),
      filename = data['filename'] as String,
      from = data['from'] is String ? DateTime.parse(data['from'] as String) : null,
      to = data['to'] is String ? DateTime.parse(data['to'] as String) : null,
      suppliedPeriod = data['periodFromHeader'] as bool,
      skipped = data['skipped'] as int,
      ocrPages = data['ocrPages'] as int? ?? 0,
      unreadablePages = data['unreadablePages'] as int? ?? 0,
      reviewItems = (data['reviewItems'] as List?)
          ?.cast<Map<Object?, Object?>>()
          .map(ReviewItem.new)
          .toList(),
      records = (data['rows'] as List).cast<Map<Object?, Object?>>();

  final String id, filename;
  final Bank bank;
  final DateTime? from, to;
  final bool suppliedPeriod;
  final int skipped, ocrPages, unreadablePages;
  final List<ReviewItem>? reviewItems;

  bool get needsReview => skipped > 0 || unreadablePages > 0;

  String get periodLabel {
    final start = from;
    final end = to;
    if (start == null || end == null) return 'Date range unavailable';
    return '${dateLabel(start)} – ${dateLabel(end)}';
  }

  String get importNotes => [
    if (skipped > 0) '$skipped unreadable rows',
    if (unreadablePages > 0) '$unreadablePages pages without readable rows',
    if (ocrPages > 0) 'Verify scanned amounts against the PDF',
  ].join(' · ');
  final List<Map<Object?, Object?>> records;

  Iterable<Entry> get entries => records.map((row) => Entry(this, row));
}

class Entry {
  Entry(this.statement, Map<Object?, Object?> data)
    : day = DateTime.parse(data['day'] as String),
      amount = data['amount'] as int,
      party = data['party'] as String,
      description = data['description'] as String,
      page = data['page'] as int,
      crop = (data['crop'] as List).cast<num>();

  final Statement statement;
  final DateTime day;
  final int amount, page;
  final String party, description;
  final List<num> crop;

  Future<Uint8List?> source() => local.invokeMethod<Uint8List>('crop', {
    'id': statement.id, 'page': page, 'crop': crop,
  });
}

class RegisterFilter {
  const RegisterFilter({this.bank, this.direction, this.range, this.min, this.max, this.party});
  final Bank? bank;
  final bool? direction;
  final DateTimeRange? range;
  final int? min, max;
  final String? party;

  int get count => [bank, direction, range, min, max, party].where((value) => value != null).length;

  bool matches(Entry row) =>
      (bank == null || row.statement.bank == bank) &&
      (direction == null || (direction! ? row.amount > 0 : row.amount < 0)) &&
      (party == null || row.party.toUpperCase() == party) &&
      (range == null || (!row.day.isBefore(range!.start) && !row.day.isAfter(range!.end))) &&
      (min == null || row.amount.abs() >= min!) &&
      (max == null || row.amount.abs() <= max!);
}

void main() => runApp(const SmartStatement());

class SmartStatement extends StatelessWidget {
  const SmartStatement({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: green, surface: paper);
    return MaterialApp(
      title: 'Smart Statement',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: paper,
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: paper,
          foregroundColor: ink,
          surfaceTintColor: Colors.transparent,
          centerTitle: false,
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: mint,
        ),
        snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: outline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: outline),
          ),
        ),
      ),
      home: const Register(),
    );
  }
}

class Register extends StatefulWidget {
  const Register({super.key});
  @override
  State<Register> createState() => _RegisterState();
}

class _RegisterState extends State<Register> {
  List<Statement> statements = [];
  final search = TextEditingController();
  RegisterFilter filter = const RegisterFilter();
  int destination = 0;
  Set<Bank>? enabledBanks;
  bool readPreferences = false;
  bool busy = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String errorText(Object error) => error is PlatformException && error.message != null
      ? error.message! : 'The local operation could not be completed.';

  void notify(String message, {SnackBarAction? action}) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), action: action));
    }
  }

  void reviewStatement(Statement statement) {
    Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => StatementReview(
        initial: statement,
        onRefresh: (updated) {
          if (!mounted) return;
          final index = statements.indexWhere((record) => record.id == updated.id);
          if (index >= 0) setState(() => statements[index] = updated);
        },
        errorText: errorText,
      ),
    ));
  }

  Future<void> load() async {
    setState(() { busy = true; loadError = null; });
    try {
      final banks = await local.invokeListMethod<String>('enabledBanks');
      if (!mounted) return;
      setState(() {
        readPreferences = true;
        enabledBanks = banks == null
            ? null
            : Bank.values.where((bank) => banks.contains(bank.name)).toSet();
      });
      final records = await local.invokeListMethod<Map<Object?, Object?>>('list') ?? [];
      if (mounted) setState(() => statements = records.map(Statement.new).toList());
    } catch (error) {
      if (mounted) setState(() => loadError = errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> saveBanks(Set<Bank> banks) async {
    await local.invokeMethod<void>('saveEnabledBanks', [
      for (final bank in Bank.values)
        if (banks.contains(bank)) bank.name,
    ]);
    if (!mounted) return;
    setState(() {
      enabledBanks = Set.unmodifiable(banks);
      if (filter.bank != null && !banks.contains(filter.bank)) {
        filter = const RegisterFilter();
      }
    });
  }

  void openSettings() {
    final banks = enabledBanks;
    if (banks == null) return;
    Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => BankSettings(
        initial: banks,
        onSave: saveBanks,
        errorText: errorText,
      ),
    ));
  }

  Future<void> add(Bank bank) async {
    setState(() => busy = true);
    try {
      final data = await local.invokeMapMethod<Object?, Object?>(
        'pickAndAdd', {'bank': bank.name},
      );
      if (data == null || !mounted) return;
      final statement = Statement(data);
      setState(() => statements.add(statement));
      final summary = statement.records.isEmpty
          ? 'Statement saved for review'
          : '${statement.records.length} transactions imported';
      notify(
        statement.importNotes.isEmpty ? summary : '$summary · ${statement.importNotes}',
        action: statement.needsReview
            ? SnackBarAction(label: 'Review', onPressed: () => reviewStatement(statement))
            : null,
      );
    } catch (error) {
      notify(
        errorText(error),
        action: error is PlatformException && error.code == 'import'
            ? SnackBarAction(label: 'Export error', onPressed: exportImportError)
            : null,
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> exportImportError() async {
    try {
      await exportDiagnosticFile(context, includeCrops: false);
    } catch (error) {
      notify(errorText(error));
    }
  }

  Future<void> remove(Statement statement) async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove imported statement?'),
        content: Text('${statement.filename} and its transactions will be removed from the register. The PDF in Files will remain there.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Remove')),
        ],
      ),
    );
    if (allowed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await local.invokeMethod<void>('remove', {'id': statement.id});
      if (mounted) setState(() => statements.remove(statement));
    } catch (error) {
      notify(errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> printRows(List<Entry> rows) async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Print current view?'),
        content: Text('The ${rows.length} displayed transactions will be sent to the printer you select.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Print')),
        ],
      ),
    );
    if (allowed != true || !mounted) return;
    try {
      await local.invokeMethod<bool>('print', [
        for (final row in rows)
          [dateLabel(row.day), row.statement.bank.label, row.party, money(row.amount, signed: true)],
      ]);
    } catch (error) {
      notify(errorText(error));
    }
  }

  Future<void> editFilters(List<String> parties) async {
    final value = await showModalBottomSheet<RegisterFilter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => FilterEditor(initial: filter, parties: parties, banks: enabledBanks ?? {}),
    );
    if (value != null && mounted) setState(() => filter = value);
  }

  void clearFilters() {
    setState(() {
      search.clear();
      filter = const RegisterFilter();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (readPreferences && enabledBanks == null && !busy) {
      return WelcomeFlow(onSave: saveBanks, errorText: errorText);
    }
    final banks = enabledBanks ?? const <Bank>{};
    final all = statements
        .where((statement) => banks.contains(statement.bank))
        .expand((statement) => statement.entries)
        .toList()
      ..sort((a, b) => b.day.compareTo(a.day));
    final parties = all.map((row) => row.party.toUpperCase()).toSet().toList()
      ..sort();
    final query = search.text.trim().toUpperCase();
    final rows = all
        .where((row) => filter.matches(row) && row.party.toUpperCase().contains(query))
        .toList();
    final credits = rows.where((row) => row.amount > 0).fold(0, (sum, row) => sum + row.amount);
    final debits = rows.where((row) => row.amount < 0).fold(0, (sum, row) => sum + row.amount);
    final filtered = query.isNotEmpty || filter.count > 0;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Row(children: [
          const IconTile(icon: Icons.receipt_long_rounded, foreground: Colors.white, background: ink),
          const SizedBox(width: 11),
          const Flexible(child: Text(
            'Smart Statement',
            style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.6),
          )),
        ]),
        actions: [
          if (destination == 0)
            IconButton(
              tooltip: 'Print current view',
              icon: const Icon(Icons.print_outlined),
              onPressed: busy || rows.isEmpty ? null : () => printRows(rows),
            ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: enabledBanks == null || busy ? null : openSettings,
          ),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: destination,
        onDestinationSelected: (index) => setState(() => destination = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt_rounded),
            label: 'Register',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_open_outlined),
            selectedIcon: Icon(Icons.folder_rounded),
            label: 'Statements',
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: destination == 0
                ? registerView(all, rows, parties, credits, debits, filtered)
                : statementView(),
          ),
        ),
      ),
    );
  }

  Widget registerView(
    List<Entry> all, List<Entry> rows, List<String> parties,
    int credits, int debits, bool filtered,
  ) {
    return CustomScrollView(
      key: const PageStorageKey('register'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          sliver: SliverList.list(children: [
            if (all.isNotEmpty) ...[
              Summary(
                count: rows.length, credits: credits, debits: debits, filtered: filtered,
              ),
              const SizedBox(height: 24),
              Row(children: [
                Expanded(child: Text('Transactions', style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: ink, fontWeight: FontWeight.w800,
                ))),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => editFilters(parties),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(filter.count == 0 ? 'Filters' : 'Filters (${filter.count})'),
                ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search party name',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: search.text.isEmpty ? null : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(search.clear),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
              if (filtered)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: clearFilters,
                    child: const Text('Clear search and filters'),
                  ),
                ),
            ],
            if (busy) const ImportProgress(label: 'Working on device…'),
            if (loadError != null)
              ListTile(
                title: Text(loadError!),
                trailing: TextButton(onPressed: busy ? null : load, child: const Text('Retry')),
              ),
            if (all.isEmpty && !busy && loadError == null)
              EmptyPanel(
                icon: Icons.account_balance_wallet_outlined,
                title: 'Your transaction register',
                description: 'Import a bank statement PDF to see your transactions together by date.',
                action: FilledButton.icon(
                  onPressed: () => setState(() => destination = 1),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add a statement'),
                ),
              ),
            if (all.isNotEmpty && rows.isEmpty)
              const EmptyPanel(
                icon: Icons.search_off_rounded,
                title: 'No matching transactions',
                description: 'Try a different party name or clear your filters.',
              ),
          ]),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (index == 0 || row.day != rows[index - 1].day)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
                    child: Row(children: [
                      Text(dateLabel(row.day), style: const TextStyle(
                        color: muted, fontWeight: FontWeight.w800, fontSize: 13,
                      )),
                      const SizedBox(width: 12),
                      const Expanded(child: Divider(color: outline)),
                    ]),
                  ),
                TransactionTile(
                  entry: row,
                  onTap: () => Navigator.push(context, MaterialPageRoute<void>(
                    builder: (_) => SourceRow(entry: row),
                  )),
                ),
              ]);
            },
          ),
        ),
      ],
    );
  }

  Widget statementView() {
    return ListView(
      key: const PageStorageKey('statements'),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      children: [
        Text('Add a statement', style: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: ink, fontWeight: FontWeight.w800,
        )),
        const SizedBox(height: 6),
        const Text('Choose a bank, then select a PDF under On My iPhone in Files.',
          style: TextStyle(color: muted)),
        const SizedBox(height: 16),
        for (final bank in Bank.values.where((bank) => enabledBanks?.contains(bank) == true))
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: SurfaceCard(
              child: ListTile(
                onTap: busy ? null : () => add(bank),
                leading: IconTile(
                  icon: bank.icon,
                  foreground: bank == Bank.saras ? green : const Color(0xff354f90),
                  background: bank == Bank.saras ? mint : const Color(0xffe9eefb),
                ),
                title: Text('Add ${bank.label}', style: const TextStyle(color: ink, fontWeight: FontWeight.w800)),
                trailing: const Icon(Icons.add_circle_outline_rounded, color: green),
              ),
            ),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Icon(Icons.lock_outline_rounded, size: 17, color: green),
            SizedBox(width: 8),
            Expanded(child: Text('Statements are processed and kept on this device.',
              style: TextStyle(color: muted))),
          ]),
        ),
        if (busy) const ImportProgress(label: 'Opening or processing statement…'),
        if (loadError != null)
          ListTile(
            title: Text(loadError!),
            trailing: TextButton(onPressed: busy ? null : load, child: const Text('Retry')),
          ),
        const SizedBox(height: 16),
        Text('Imported statements', style: Theme.of(context).textTheme.titleLarge?.copyWith(
          color: ink, fontWeight: FontWeight.w800,
        )),
        const SizedBox(height: 10),
        if (statements.isEmpty && !busy && loadError == null)
          const Text('Your imported PDFs will appear here.', style: TextStyle(color: muted)),
        for (final statement in statements.reversed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SurfaceCard(
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                leading: const IconTile(
                  icon: Icons.picture_as_pdf_outlined, foreground: green, background: mint,
                ),
                title: Text(statement.bank.label, style: const TextStyle(color: ink, fontWeight: FontWeight.w800)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(statement.filename, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(statement.periodLabel),
                    Text('${statement.records.length} transactions'
                      '${statement.suppliedPeriod ? '' : ' · dates from transactions'}'),
                    if (enabledBanks?.contains(statement.bank) == false)
                      const Text('Hidden from register', style: TextStyle(color: muted)),
                    if (statement.importNotes.isNotEmpty)
                      Text(statement.importNotes, style: const TextStyle(color: Color(0xff82431e))),
                    if (statement.needsReview)
                      TextButton.icon(
                        onPressed: busy ? null : () => reviewStatement(statement),
                        icon: const Icon(Icons.find_in_page_outlined, size: 18),
                        label: const Text('Review unreadable entries'),
                      ),
                  ]),
                ),
                trailing: IconButton(
                  tooltip: 'Remove statement',
                  onPressed: busy ? null : () => remove(statement),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class SurfaceCard extends StatelessWidget {
  const SurfaceCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: outline),
      borderRadius: BorderRadius.circular(18),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, required this.foreground, required this.background});
  final IconData icon;
  final Color foreground, background;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
    child: SizedBox.square(dimension: 40, child: Icon(icon, size: 21, color: foreground)),
  );
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel({super.key, required this.icon, required this.title, required this.description, this.action});
  final IconData icon;
  final String title, description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(children: [
        IconTile(icon: icon, foreground: green, background: mint),
        const SizedBox(height: 14),
        Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge?.copyWith(
          color: ink, fontWeight: FontWeight.w800,
        )),
        const SizedBox(height: 7),
        Text(description, textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.5)),
        if (action != null) ...[const SizedBox(height: 18), action!],
      ]),
    ),
  );
}

class ImportProgress extends StatelessWidget {
  const ImportProgress({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: muted)),
      const SizedBox(height: 6),
      const LinearProgressIndicator(),
    ]),
  );
}

class TransactionTile extends StatelessWidget {
  const TransactionTile({super.key, required this.entry, required this.onTap});
  final Entry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final debit = entry.amount < 0;
    final color = debit ? red : green;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SurfaceCard(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              IconTile(
                icon: debit ? Icons.north_east_rounded : Icons.south_west_rounded,
                foreground: color,
                background: debit ? rose : mint,
              ),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(entry.party, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: ink, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(entry.statement.bank.label, style: const TextStyle(color: muted, fontSize: 12)),
              ])),
              const SizedBox(width: 8),
              Flexible(child: Text(money(entry.amount, signed: true),
                textAlign: TextAlign.right,
                style: TextStyle(color: color, fontWeight: FontWeight.w800, fontFeatures: amountFeatures))),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, size: 16, color: muted),
            ]),
          ),
        ),
      ),
    );
  }
}

class Summary extends StatelessWidget {
  const Summary({super.key, required this.count, required this.credits, required this.debits, required this.filtered});
  final int count, credits, debits;
  final bool filtered;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [ink, Color(0xff1b5046)],
      ),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(filtered ? 'Filtered activity' : 'Account activity',
        style: const TextStyle(color: Color(0xffc3e0d6), fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text('$count ${count == 1 ? 'transaction' : 'transactions'}',
        style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.7)),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Divider(color: Color(0xff52766d), height: 1),
      ),
      Wrap(spacing: 28, runSpacing: 14, children: [
        for (final item in [
          ('Credits', credits, const Color(0xffa9e8c8)),
          ('Debits', debits, const Color(0xffffc1ba)),
        ])
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item.$1, style: const TextStyle(color: Color(0xffd9ede7))),
            const SizedBox(height: 3),
            Text(money(item.$2, signed: true), style: TextStyle(
              color: item.$3, fontWeight: FontWeight.w800, fontSize: 19, fontFeatures: amountFeatures,
            )),
          ]),
      ]),
    ]),
  );
}

class SourceRow extends StatefulWidget {
  const SourceRow({super.key, required this.entry});
  final Entry entry;
  @override
  State<SourceRow> createState() => _SourceRowState();
}

class _SourceRowState extends State<SourceRow> {
  late final image = widget.entry.source();

  @override
  Widget build(BuildContext context) {
    final row = widget.entry;
    return Scaffold(
      appBar: AppBar(title: const Text('Original transaction')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          SurfaceCard(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(row.party, style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: ink, fontWeight: FontWeight.w800,
                )),
                const SizedBox(height: 6),
                Text('${dateLabel(row.day)} · ${row.statement.bank.label}',
                  style: const TextStyle(color: muted)),
                const SizedBox(height: 10),
                Text(money(row.amount, signed: true), style: TextStyle(
                  fontSize: 25, fontWeight: FontWeight.w800,
                  color: row.amount < 0 ? red : green, fontFeatures: amountFeatures,
                )),
              ]),
            ),
          ),
          const SizedBox(height: 22),
          FutureBuilder<Uint8List?>(
            future: image,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.data == null) return const Text('Could not render the original row.');
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('PDF preview · Page ${row.page + 1}',
                  style: const TextStyle(color: ink, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                SurfaceCard(child: SizedBox(
                  height: 180,
                  child: InteractiveViewer(
                    minScale: 1, maxScale: 8,
                    child: Center(child: Image.memory(snapshot.data!, semanticLabel: 'Cropped PDF transaction')),
                  ),
                )),
                const SizedBox(height: 8),
                const Text('Pinch to zoom', style: TextStyle(color: muted)),
              ]);
            },
          ),
          if (row.description.isNotEmpty) ...[
            const SizedBox(height: 24),
            const Text('Statement narration', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            SelectableText(row.description),
          ],
        ]),
      ),
    );
  }
}

class FilterEditor extends StatefulWidget {
  const FilterEditor({super.key, required this.initial, required this.parties, required this.banks});
  final RegisterFilter initial;
  final List<String> parties;
  final Set<Bank> banks;
  @override
  State<FilterEditor> createState() => _FilterEditorState();
}

class _FilterEditorState extends State<FilterEditor> {
  late Bank? bank = widget.initial.bank;
  late bool? direction = widget.initial.direction;
  late DateTimeRange? range = widget.initial.range;
  late String? party = widget.parties.contains(widget.initial.party) ? widget.initial.party : null;
  late final min = TextEditingController(text: editMoney(widget.initial.min));
  late final max = TextEditingController(text: editMoney(widget.initial.max));
  String? invalid;

  String editMoney(int? paise) => paise == null ? '' : (paise / 100).toStringAsFixed(2);

  @override
  void dispose() {
    min.dispose();
    max.dispose();
    super.dispose();
  }

  int? parse(String text) {
    final value = text.trim();
    if (!RegExp(r'^\d{1,13}(\.\d{1,2})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    return int.parse(parts.first) * 100 + (parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0);
  }

  void apply() {
    final low = parse(min.text);
    final high = parse(max.text);
    if ((low == null && min.text.trim().isNotEmpty) ||
        (high == null && max.text.trim().isNotEmpty) ||
        (low != null && high != null && low > high)) {
      setState(() => invalid = 'Enter valid amounts with the minimum at or below the maximum.');
      return;
    }
    Navigator.pop(context, RegisterFilter(
      bank: bank, direction: direction, range: range, party: party, min: low, max: high,
    ));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Filter transactions', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        DropdownButtonFormField<Bank>(
          initialValue: bank, decoration: const InputDecoration(labelText: 'Bank'),
          items: [
            const DropdownMenuItem(child: Text('All banks')),
            for (final value in Bank.values.where(widget.banks.contains)) DropdownMenuItem(value: value, child: Text(value.label)),
          ],
          onChanged: (value) => setState(() => bank = value),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: party, decoration: const InputDecoration(labelText: 'Party'),
          isExpanded: true,
          items: [
            const DropdownMenuItem(child: Text('All parties')),
            for (final name in widget.parties)
              DropdownMenuItem(value: name, child: Text(name, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => party = value),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<bool>(
          initialValue: direction, decoration: const InputDecoration(labelText: 'Direction'),
          items: const [
            DropdownMenuItem(child: Text('Credits and debits')),
            DropdownMenuItem(value: true, child: Text('Credits')),
            DropdownMenuItem(value: false, child: Text('Debits')),
          ],
          onChanged: (value) => setState(() => direction = value),
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.calendar_today_outlined),
          title: Text(range == null ? 'Any date' : '${dateLabel(range!.start)} – ${dateLabel(range!.end)}'),
          trailing: range == null ? null : IconButton(
            tooltip: 'Clear dates', onPressed: () => setState(() => range = null), icon: const Icon(Icons.close),
          ),
          onTap: () async {
            final value = await showDateRangePicker(
              context: context, firstDate: DateTime(1900), lastDate: DateTime(2200),
              initialDateRange: range,
            );
            if (value != null && mounted) setState(() => range = value);
          },
        ),
        const SizedBox(height: 4),
        const Text('Amount range (₹)'),
        const SizedBox(height: 6),
        Row(children: [
          for (final field in [(min, 'Minimum'), (max, 'Maximum')]) ...[
            if (field.$1 == max) const SizedBox(width: 10),
            Expanded(child: TextField(
              controller: field.$1, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: field.$2),
            )),
          ],
        ]),
        if (invalid != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(invalid!, style: const TextStyle(color: red))),
        const SizedBox(height: 18),
        FilledButton(onPressed: apply, child: const Text('Apply filters')),
        TextButton(onPressed: () => Navigator.pop(context, const RegisterFilter()), child: const Text('Clear filters')),
      ]),
    ),
  );
}
