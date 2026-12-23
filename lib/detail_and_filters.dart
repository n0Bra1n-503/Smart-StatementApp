part of 'main.dart';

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
    final credit = row.amount > 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Transaction')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          SurfaceCard(child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Column(children: [
              BankBadge(bank: row.statement.bank, size: 56),
              const SizedBox(height: 14),
              Text(row.party, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              FittedBox(fit: BoxFit.scaleDown, child: Text(money(row.amount, signed: true), style: TextStyle(
                fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: -1,
                color: credit ? context.colors.green : context.colors.ink, fontFeatures: amountFeatures,
              ))),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: credit ? context.colors.mint : context.colors.rose, borderRadius: BorderRadius.circular(20),
                ),
                child: Text(credit ? 'Money in' : 'Money out', style: TextStyle(
                  color: credit ? context.colors.green : context.colors.red, fontWeight: FontWeight.w700, fontSize: 12,
                )),
              ),
              const SizedBox(height: 20),
              const Divider(),
              _Detail('Date', dayLabel(row.day)),
              const Divider(),
              _Detail('Bank', row.statement.bank.label),
              const Divider(),
              _Detail('File', row.statement.filename),
            ]),
          )),
          FutureBuilder<Uint8List?>(
            future: image,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.data == null) {
                return const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: ErrorBanner(message: 'Could not render the original row.'),
                );
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SectionTitle('Original row', trailing: 'Page ${row.page + 1} · Pinch to zoom'),
                SurfaceCard(child: SizedBox(
                  height: 180,
                  child: InteractiveViewer(
                    minScale: 1, maxScale: 8,
                    child: Center(child: Image.memory(snapshot.data!, semanticLabel: 'Cropped PDF transaction')),
                  ),
                )),
              ]);
            },
          ),
          if (row.description.isNotEmpty) ...[
            const SectionTitle('Statement narration'),
            SurfaceCard(child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Row(children: [
                Expanded(child: SelectableText(row.description, style: const TextStyle(height: 1.5))),
                IconButton(
                  tooltip: 'Copy narration',
                  color: context.colors.muted,
                  icon: const Icon(Icons.copy_rounded, size: 20),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: row.description));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Narration copied')));
                    }
                  },
                ),
              ]),
            )),
          ],
        ]),
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => MergeSemantics(child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 13),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(color: context.colors.muted)),
      const SizedBox(width: 20),
      Expanded(child: Text(value, textAlign: TextAlign.right,
        style: TextStyle(color: context.colors.ink, fontWeight: FontWeight.w600))),
    ]),
  ));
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
        Text('Filter transactions', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        const _FieldLabel('Bank'),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('All banks'), selected: bank == null,
            onSelected: (_) => setState(() => bank = null)),
          for (final value in Bank.values.where(widget.banks.contains))
            ChoiceChip(label: Text(value.label), selected: bank == value,
              onSelected: (_) => setState(() => bank = value)),
        ]),
        const SizedBox(height: 14),
        const _FieldLabel('Type'),
        Wrap(spacing: 8, children: [
          for (final (value, label) in const [(null, 'All'), (true, 'Money in'), (false, 'Money out')])
            ChoiceChip(label: Text(label), selected: direction == value,
              onSelected: (_) => setState(() => direction = value)),
        ]),
        const SizedBox(height: 14),
        const _FieldLabel('Party'),
        DropdownButtonFormField<String>(
          initialValue: party,
          isExpanded: true,
          items: [
            const DropdownMenuItem(child: Text('All parties')),
            for (final name in widget.parties)
              DropdownMenuItem(value: name, child: Text(name, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => party = value),
        ),
        const SizedBox(height: 10),
        const SizedBox(height: 14),
        const _FieldLabel('Dates'),
        ListTile(
          tileColor: context.colors.card,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: context.colors.outline), borderRadius: BorderRadius.circular(14),
          ),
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
        const SizedBox(height: 14),
        const _FieldLabel('Amount range (₹)'),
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
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(invalid!, style: TextStyle(color: context.colors.red))),
        const SizedBox(height: 18),
        FilledButton(onPressed: apply, child: const Text('Apply filters')),
        TextButton(onPressed: () => Navigator.pop(context, const RegisterFilter()), child: const Text('Clear filters')),
      ]),
    ),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: TextStyle(color: context.colors.muted, fontWeight: FontWeight.w700, fontSize: 13)),
  );
}
