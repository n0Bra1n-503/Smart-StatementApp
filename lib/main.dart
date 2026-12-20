import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const local = MethodChannel('smartstatement/local');
const ink = Color(0xff17322b);
const green = Color(0xff176547);
const red = Color(0xffa53539);
const muted = Color(0xff59716a);
const paper = Color(0xfff4f7f4);

enum Bank {
  saras('Saraswat', Icons.account_balance_outlined),
  indus('IndusInd', Icons.account_balance_wallet_outlined);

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
      from = DateTime.parse(data['from'] as String),
      to = DateTime.parse(data['to'] as String),
      suppliedPeriod = data['periodFromHeader'] as bool,
      skipped = data['skipped'] as int,
      records = (data['rows'] as List).cast<Map<Object?, Object?>>();

  final String id, filename;
  final Bank bank;
  final DateTime from, to;
  final bool suppliedPeriod;
  final int skipped;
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
        inputDecorationTheme: const InputDecorationTheme(
          filled: true, fillColor: Colors.white, border: OutlineInputBorder(),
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

  void notify(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> load() async {
    setState(() { busy = true; loadError = null; });
    try {
      final records = await local.invokeListMethod<Map<Object?, Object?>>('list') ?? [];
      if (mounted) setState(() => statements = records.map(Statement.new).toList());
    } catch (error) {
      if (mounted) setState(() => loadError = errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add(Bank bank) async {
    final file = await showModalBottomSheet<String>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (_) => Inbox(bank: bank),
    );
    if (file == null || !mounted) return;
    setState(() => busy = true);
    try {
      final data = await local.invokeMapMethod<Object?, Object?>('add', {'file': file, 'bank': bank.name});
      if (data == null || !mounted) return;
      final statement = Statement(data);
      setState(() => statements.add(statement));
      notify('${statement.records.length} transactions imported${statement.skipped > 0 ? ' · ${statement.skipped} unreadable rows' : ''}');
    } catch (error) {
      notify(errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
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

  @override
  Widget build(BuildContext context) {
    final all = statements.expand((statement) => statement.entries).toList()
      ..sort((a, b) => b.day.compareTo(a.day));
    final parties = all.map((row) => row.party.toUpperCase()).toSet().toList()..sort();
    final query = search.text.trim().toUpperCase();
    final rows = all.where((row) => filter.matches(row) && row.party.toUpperCase().contains(query)).toList();
    final credits = rows.where((row) => row.amount > 0).fold(0, (sum, row) => sum + row.amount);
    final debits = rows.where((row) => row.amount < 0).fold(0, (sum, row) => sum + row.amount);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart Statement', style: TextStyle(fontWeight: FontWeight.w800, color: ink)),
        actions: [
          IconButton(
            tooltip: 'Print current view', icon: const Icon(Icons.print_outlined),
            onPressed: busy || rows.isEmpty ? null : () => printRows(rows),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
              sliver: SliverList.list(children: [
                Summary(count: rows.length, credits: credits, debits: debits),
                const SizedBox(height: 20),
                Text('Statements', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final bank in Bank.values)
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => add(bank),
                      icon: Icon(bank.icon, size: 17), label: Text('Add ${bank.label}'),
                    ),
                ]),
                if (busy) const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator(),
                ),
                if (loadError != null)
                  ListTile(title: Text(loadError!), trailing: TextButton(onPressed: load, child: const Text('Retry'))),
                for (final statement in statements)
                  Card(
                    color: Colors.white, elevation: 0, margin: const EdgeInsets.only(top: 7),
                    child: ListTile(
                      leading: Icon(statement.bank.icon, color: green),
                      title: Text('${statement.bank.label} · ${statement.filename}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${dateLabel(statement.from)} – ${dateLabel(statement.to)}\n'
                        '${statement.records.length} rows${statement.suppliedPeriod ? '' : ' · dates from transactions'}'
                        '${statement.skipped == 0 ? '' : ' · ${statement.skipped} unreadable'}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Remove statement', onPressed: busy ? null : () => remove(statement),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  ),
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(child: Text('Transactions', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold))),
                  TextButton.icon(
                    icon: const Icon(Icons.tune),
                    label: Text(filter.count == 0 ? 'Filters' : 'Filters (${filter.count})'),
                    onPressed: all.isEmpty || busy ? null : () async {
                      final value = await showModalBottomSheet<RegisterFilter>(
                        context: context, isScrollControlled: true, showDragHandle: true,
                        useSafeArea: true, builder: (_) => FilterEditor(initial: filter, parties: parties),
                      );
                      if (value != null && mounted) setState(() => filter = value);
                    },
                  ),
                ]),
                if (all.isNotEmpty)
                  TextField(
                    controller: search, onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Search party name', prefixIcon: const Icon(Icons.search),
                      suffixIcon: query.isEmpty ? null : IconButton(
                        tooltip: 'Clear search', onPressed: () => setState(search.clear), icon: const Icon(Icons.close),
                      ),
                    ),
                  ),
                if (rows.isEmpty && !busy)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 34),
                    child: Center(child: Text(
                      all.isEmpty ? 'Add a statement to start your register.' : 'No transactions match these filters.',
                      style: const TextStyle(color: muted),
                    )),
                  ),
              ]),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final row = rows[i];
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (i == 0 || row.day != rows[i - 1].day)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(3, 14, 3, 7),
                        child: Text(dateLabel(row.day), style: const TextStyle(color: muted, fontWeight: FontWeight.w700)),
                      ),
                    Card(
                      color: Colors.white, elevation: 0, margin: const EdgeInsets.only(bottom: 5),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 3),
                        title: Text(row.party, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
                        subtitle: Text(row.statement.bank.label),
                        trailing: Text(money(row.amount, signed: true),
                          style: TextStyle(fontWeight: FontWeight.w700, color: row.amount < 0 ? red : green)),
                        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SourceRow(entry: row))),
                      ),
                    ),
                  ]);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Summary extends StatelessWidget {
  const Summary({super.key, required this.count, required this.credits, required this.debits});
  final int count, credits, debits;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(24)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.lock_outline, color: Color(0xffb4e6ce), size: 16),
          SizedBox(width: 7),
          Text('On-device register', style: TextStyle(color: Color(0xffb4e6ce), fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 13),
        Text('$count transactions', style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 13),
        Wrap(spacing: 24, runSpacing: 12, children: [
          for (final item in [('Credits', credits, const Color(0xffa3e4bb)), ('Debits', debits, const Color(0xffffb9b6))])
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.$1, style: const TextStyle(color: Color(0xffdaebe1))),
              Text(money(item.$2, signed: true), style: TextStyle(color: item.$3, fontWeight: FontWeight.w700, fontSize: 17)),
            ]),
        ]),
      ]),
    );
  }
}

class Inbox extends StatefulWidget {
  const Inbox({super.key, required this.bank});
  final Bank bank;

  @override
  State<Inbox> createState() => _InboxState();
}

class _InboxState extends State<Inbox> with WidgetsBindingObserver {
  late Future<List<String>> files;

  Future<List<String>> read() async => await local.invokeListMethod<String>('inbox') ?? [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    files = read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() => files = read());
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .48,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Add ${widget.bank.label} statement', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('In Files, copy the PDF to On My iPhone → Smart Statement. Then select it below.'),
          TextButton.icon(
            onPressed: () => setState(() => files = read()),
            icon: const Icon(Icons.refresh), label: const Text('Refresh local files'),
          ),
          Expanded(
            child: FutureBuilder<List<String>>(
              future: files,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) return const Center(child: Text('Could not open the local folder.'));
                final names = snapshot.data ?? [];
                if (names.isEmpty) return const Center(child: Text('No PDFs in the local folder.'));
                return ListView.builder(
                  itemCount: names.length,
                  itemBuilder: (_, i) => ListTile(
                    leading: const Icon(Icons.picture_as_pdf_outlined),
                    title: Text(names[i]),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(context, names[i]),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    ),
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
          Text(row.party, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text('${dateLabel(row.day)} · ${row.statement.bank.label} · Page ${row.page + 1}'),
          const SizedBox(height: 8),
          Text(money(row.amount, signed: true), style: TextStyle(
            fontSize: 24, fontWeight: FontWeight.bold, color: row.amount < 0 ? red : green,
          )),
          const SizedBox(height: 22),
          FutureBuilder<Uint8List?>(
            future: image,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.data == null) return const Text('Could not render the original row.');
              return Container(
                height: 200,
                padding: const EdgeInsets.all(8),
                color: Colors.white,
                child: InteractiveViewer(
                  minScale: 1, maxScale: 8,
                  child: Center(child: Image.memory(snapshot.data!, semanticLabel: 'Cropped PDF transaction')),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          const Text('Pinch to zoom', style: TextStyle(color: muted)),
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
  const FilterEditor({super.key, required this.initial, required this.parties});
  final RegisterFilter initial;
  final List<String> parties;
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
            for (final value in Bank.values) DropdownMenuItem(value: value, child: Text(value.label)),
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
