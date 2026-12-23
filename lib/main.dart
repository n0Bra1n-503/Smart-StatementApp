import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

part 'components.dart';
part 'detail_and_filters.dart';
part 'onboarding.dart';
part 'statement_review.dart';
part 'theme.dart';

const local = MethodChannel('smartstatement/local');
enum Bank {
  saras('Saraswat', Icons.account_balance_outlined,
    Color(0xff0b6e99), Color(0xffe2f2f9), Color(0xff7fcdee), Color(0xff14303f)),
  indus('IndusInd', Icons.account_balance_wallet_outlined,
    Color(0xff8c3b2e), Color(0xfff8e9e4), Color(0xfff0a493), Color(0xff38231e)),
  axis('Axis Bank', Icons.account_balance_rounded,
    Color(0xff84245a), Color(0xfff8e8f1), Color(0xffec9cc6), Color(0xff38202f)),
  sbi('SBI', Icons.savings_outlined,
    Color(0xff5b3fa8), Color(0xffefeafa), Color(0xffc4adf5), Color(0xff2b2247)),
  bob('Bank of Baroda', Icons.currency_rupee_rounded,
    Color(0xffa8470a), Color(0xfffdeee2), Color(0xfffbb482), Color(0xff3a2516)),
  canara('Canara', Icons.assured_workload_outlined,
    Color(0xff00687a), Color(0xffe0f4f7), Color(0xff6fd5e6), Color(0xff0f3338)),
  icici('ICICI', Icons.corporate_fare_rounded,
    Color(0xff7a5900), Color(0xfffbf0d2), Color(0xffecc55c), Color(0xff342a0e)),
  hdfc('HDFC', Icons.apartment_rounded,
    Color(0xff1f4fa3), Color(0xffe6eefb), Color(0xff9dbcf7), Color(0xff172a4a)),
  rbl('RBL', Icons.account_tree_outlined,
    Color(0xffa3243b), Color(0xfffbe7ea), Color(0xfff59aaa), Color(0xff3d1b22));

  const Bank(this.label, this.icon, this._color, this._tint, this._darkColor, this._darkTint);
  final String label;
  final IconData icon;
  final Color _color, _tint, _darkColor, _darkTint;

  /// Whether a search typed by the user means this bank.
  bool matches(String query) {
    final words = query.trim().toLowerCase();
    final fullName = switch (this) {
      saras => 'saraswat co-operative bank',
      indus => 'indusind bank',
      axis => 'axis bank',
      sbi => 'state bank of india',
      bob => 'bank of baroda bob',
      canara => 'canara bank',
      icici => 'icici bank',
      hdfc => 'hdfc bank',
      rbl => 'rbl bank ratnakar',
    };
    return label.toLowerCase().contains(words) || fullName.contains(words);
  }

  Color color(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _darkColor : _color;
  Color tint(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _darkTint : _tint;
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

String dayLabel(DateTime day) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${days[day.weekday - 1]}, ${dateLabel(day)}';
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

  /// Replaces the bank and direction, which the quick chips control.
  RegisterFilter quick({required Bank? bank, required bool? direction}) => RegisterFilter(
    bank: bank, direction: direction, range: range, min: min, max: max, party: party,
  );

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
    return MaterialApp(
      title: 'Smart Statement',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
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

  /// Picks a PDF and imports it, asking for its password when it has one.
  Future<Map<Object?, Object?>?> pickStatement(Bank bank) async {
    var method = 'pickAndAdd';
    var arguments = <String, String>{'bank': bank.name};
    while (true) {
      try {
        return await local.invokeMapMethod<Object?, Object?>(method, arguments);
      } on PlatformException catch (error) {
        if (error.code != 'password' && error.code != 'wrongPassword') rethrow;
        final password = !mounted ? null : await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (_) => PasswordDialog(wrong: error.code == 'wrongPassword'),
        );
        if (password == null) {
          await local.invokeMethod<void>('cancelUnlock');
          return null;
        }
        method = 'unlockAndAdd';
        arguments = {'password': password};
      }
    }
  }

  Future<void> add(Bank bank) async {
    setState(() => busy = true);
    try {
      final data = await pickStatement(bank);
      if (data == null || !mounted) return;
      final statement = Statement(data);
      HapticFeedback.mediumImpact();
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
        toolbarHeight: 64,
        title: Text(
          destination == 0 ? 'Register' : 'Statements',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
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
          const SizedBox(width: 10),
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
    final days = <DateTime, List<Entry>>{};
    for (final row in rows) {
      days.putIfAbsent(row.day, () => []).add(row);
    }
    final groups = days.values.toList();
    final banks = Bank.values.where((bank) => enabledBanks?.contains(bank) == true).toList();

    Widget chip(String label, bool selected, RegisterFilter next) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) {
          HapticFeedback.selectionClick();
          setState(() => filter = next);
        },
      ),
    );

    return CustomScrollView(
      key: const PageStorageKey('register'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          sliver: SliverList.list(children: [
            if (all.isNotEmpty) ...[
              Summary(
                count: rows.length, credits: credits, debits: debits, filtered: filtered,
              ),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: TextField(
                  controller: search,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search party name',
                    prefixIcon: Icon(Icons.search_rounded, color: context.colors.muted),
                    suffixIcon: search.text.isEmpty ? null : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () => setState(search.clear),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                )),
                const SizedBox(width: 10),
                Badge(
                  isLabelVisible: filter.count > 0,
                  label: Text('${filter.count}'),
                  backgroundColor: context.colors.accent,
                  child: IconButton.outlined(
                    tooltip: 'Filters',
                    onPressed: busy ? null : () => editFilters(parties),
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(50),
                      backgroundColor: context.colors.card,
                      side: BorderSide(color: context.colors.outline),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: const Icon(Icons.tune_rounded),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  chip('All', filter.bank == null && filter.direction == null,
                    filter.quick(bank: null, direction: null)),
                  chip('Money in', filter.direction == true,
                    filter.quick(bank: filter.bank, direction: filter.direction == true ? null : true)),
                  chip('Money out', filter.direction == false,
                    filter.quick(bank: filter.bank, direction: filter.direction == false ? null : false)),
                  if (banks.length > 1)
                    for (final bank in banks)
                      chip(bank.label, filter.bank == bank,
                        filter.quick(bank: filter.bank == bank ? null : bank, direction: filter.direction)),
                ]),
              ),
              if (filtered)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: clearFilters,
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                    label: const Text('Clear search and filters'),
                  ),
                ),
            ],
            if (busy) const ImportProgress(label: 'Working on device…'),
            if (loadError != null)
              ErrorBanner(message: loadError!, onRetry: busy ? null : load),
            if (all.isEmpty && !busy && loadError == null)
              EmptyPanel(
                icon: Icons.receipt_long_rounded,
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
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          sliver: SliverList.builder(
            itemCount: groups.length,
            itemBuilder: (context, index) => DayGroup(
              rows: groups[index],
              onTap: (row) => Navigator.push(context, MaterialPageRoute<void>(
                builder: (_) => SourceRow(entry: row),
              )),
            ),
          ),
        ),
      ],
    );
  }

  Widget statementView() {
    return ListView(
      key: const PageStorageKey('statements'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        const PrivacyNote(),
        const SectionTitle('Add a statement'),
        SurfaceCard(child: Column(children: [
          for (final (index, bank) in Bank.values.where((bank) => enabledBanks?.contains(bank) == true).indexed) ...[
            if (index > 0) const Divider(indent: 70),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              onTap: busy ? null : () => add(bank),
              leading: BankBadge(bank: bank),
              title: Text('Add ${bank.label}', style: TextStyle(color: context.colors.ink, fontWeight: FontWeight.w700)),
              subtitle: Text('Choose a PDF', style: TextStyle(color: context.colors.muted, fontSize: 13)),
              trailing: Icon(Icons.add_circle_rounded, color: context.colors.accent, size: 28),
            ),
          ],
        ])),
        Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text('Choose a PDF from Recents or Browse in Files.',
            style: TextStyle(color: context.colors.muted, fontSize: 12)),
        ),
        if (busy) const ImportProgress(label: 'Opening or processing statement…'),
        if (loadError != null)
          ErrorBanner(message: loadError!, onRetry: busy ? null : load),
        SectionTitle('Imported statements',
          trailing: statements.isEmpty ? null : '${statements.length}'),
        if (statements.isEmpty && !busy && loadError == null)
          Text('Your imported PDFs will appear here.', style: TextStyle(color: context.colors.muted)),
        for (final statement in statements.reversed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: StatementCard(
              statement: statement,
              hidden: enabledBanks?.contains(statement.bank) == false,
              onRemove: busy ? null : () => remove(statement),
              onReview: busy ? null : () => reviewStatement(statement),
            ),
          ),
      ],
    );
  }
}
