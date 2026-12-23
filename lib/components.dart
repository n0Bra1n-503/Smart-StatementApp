part of 'main.dart';

class SurfaceCard extends StatelessWidget {
  const SurfaceCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.card,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: context.colors.outline),
      borderRadius: BorderRadius.circular(18),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class IconTile extends StatelessWidget {
  const IconTile({
    super.key, required this.icon, this.foreground, this.background, this.size = 42,
  });
  final IconData icon;
  final Color? foreground, background;
  final double size;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: background ?? context.colors.accentTint, borderRadius: BorderRadius.circular(size * 0.3)),
    child: SizedBox.square(dimension: size, child: Icon(icon, size: size * 0.52, color: foreground ?? context.colors.accent)),
  );
}

class BankBadge extends StatelessWidget {
  const BankBadge({super.key, required this.bank, this.size = 42});
  final Bank bank;
  final double size;

  @override
  Widget build(BuildContext context) =>
      IconTile(icon: bank.icon, foreground: bank.color(context), background: bank.tint(context), size: size);
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
      Expanded(child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      )),
      if (trailing != null)
        Text(trailing!, style: TextStyle(color: context.colors.muted, fontSize: 13)),
    ]),
  );
}

class PrivacyNote extends StatelessWidget {
  const PrivacyNote({super.key, this.text = 'Statements are processed and kept on this device.'});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: context.colors.accentTint, borderRadius: BorderRadius.circular(14)),
    child: Row(children: [
      Icon(Icons.lock_outline_rounded, size: 19, color: context.colors.accent),
      const SizedBox(width: 10),
      Expanded(child: Text(text, style: TextStyle(color: context.colors.ink, fontSize: 13, height: 1.4))),
    ]),
  );
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner({super.key, required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
    decoration: BoxDecoration(color: context.colors.rose, borderRadius: BorderRadius.circular(14)),
    child: Row(children: [
      Icon(Icons.error_outline_rounded, color: context.colors.red),
      const SizedBox(width: 10),
      Expanded(child: Text(message, style: TextStyle(color: context.colors.ink))),
      if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Retry')),
    ]),
  );
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel({super.key, required this.icon, required this.title, required this.description, this.action});
  final IconData icon;
  final String title, description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
    child: Column(children: [
      IconTile(icon: icon, size: 76),
      const SizedBox(height: 20),
      Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(description, textAlign: TextAlign.center, style: TextStyle(color: context.colors.muted, height: 1.5)),
      if (action != null) ...[const SizedBox(height: 22), action!],
    ]),
  );
}

class ImportProgress extends StatelessWidget {
  const ImportProgress({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Semantics(
      liveRegion: true,
      child: SurfaceCard(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 14),
          Expanded(child: Text(label, style: TextStyle(color: context.colors.ink, fontWeight: FontWeight.w600))),
        ]),
      )),
    ),
  );
}

class Summary extends StatelessWidget {
  const Summary({super.key, required this.count, required this.credits, required this.debits, required this.filtered});
  final int count, credits, debits;
  final bool filtered;

  @override
  Widget build(BuildContext context) {
    final total = credits - debits;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xff1c1d4a), Color(0xff3d40a8)],
        ),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 24, offset: const Offset(0, 10))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          '${filtered ? 'Filtered net flow' : 'Net flow'} · $count ${count == 1 ? 'transaction' : 'transactions'}',
          style: const TextStyle(color: Color(0xffc9cbf5), fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(money(credits + debits, signed: true), style: const TextStyle(
            color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800,
            letterSpacing: -1, fontFeatures: amountFeatures,
          )),
        ),
        const SizedBox(height: 14),
        if (total > 0) ExcludeSemantics(child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(height: 6, child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (credits > 0) Expanded(
              flex: (credits * 1000 ~/ total).clamp(1, 1000),
              child: const ColoredBox(color: Color(0xff8fe0b8)),
            ),
            if (credits > 0 && debits < 0) const SizedBox(width: 3),
            if (debits < 0) Expanded(
              flex: (-debits * 1000 ~/ total).clamp(1, 1000),
              child: const ColoredBox(color: Color(0xffffaca3)),
            ),
          ])),
        )),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _Total('Money in', credits, const Color(0xff8fe0b8), Icons.south_west_rounded)),
          const SizedBox(width: 10),
          Expanded(child: _Total('Money out', debits, const Color(0xffffaca3), Icons.north_east_rounded)),
        ]),
      ]),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.value, this.color, this.icon);
  final String label;
  final int value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(child: Text(label, style: const TextStyle(color: Color(0xffe2e3fb), fontSize: 12))),
        ]),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(money(value, signed: true), style: TextStyle(
            color: color, fontWeight: FontWeight.w800, fontSize: 17, fontFeatures: amountFeatures,
          )),
        ),
      ]),
    ),
  );
}

/// One day's transactions, grouped into a single card.
class DayGroup extends StatelessWidget {
  const DayGroup({super.key, required this.rows, required this.onTap});
  final List<Entry> rows;
  final ValueChanged<Entry> onTap;

  @override
  Widget build(BuildContext context) {
    final net = rows.fold(0, (sum, row) => sum + row.amount);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Row(children: [
          Expanded(child: Text(dayLabel(rows.first.day), style: TextStyle(
            color: context.colors.muted, fontWeight: FontWeight.w700, fontSize: 13,
          ))),
          Text(money(net, signed: true), style: TextStyle(
            color: context.colors.muted, fontSize: 12, fontFeatures: amountFeatures,
          )),
        ]),
      ),
      SurfaceCard(child: Column(children: [
        for (final (index, row) in rows.indexed) ...[
          if (index > 0) const Divider(indent: 68),
          TransactionTile(entry: row, onTap: () => onTap(row)),
        ],
      ])),
    ]);
  }
}

class TransactionTile extends StatelessWidget {
  const TransactionTile({super.key, required this.entry, required this.onTap});
  final Entry entry;
  final VoidCallback onTap;

  static String initials(String name) {
    final words = name.split(RegExp(r'[^A-Za-z0-9]+')).where((word) => word.isNotEmpty).toList();
    if (words.isEmpty) return '#';
    return words.take(2).map((word) => word[0]).join().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final credit = entry.amount > 0;
    final bank = entry.statement.bank;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(children: [
          ExcludeSemantics(child: Container(
            width: 42, height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bank.tint(context), shape: BoxShape.circle),
            child: Text(initials(entry.party), textScaler: TextScaler.noScaling, style: TextStyle(
              color: bank.color(context), fontWeight: FontWeight.w800, fontSize: 14,
            )),
          )),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(entry.party, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.colors.ink, fontWeight: FontWeight.w700, fontSize: 15, height: 1.25)),
            const SizedBox(height: 3),
            Text(bank.label, style: TextStyle(color: context.colors.muted, fontSize: 12)),
          ])),
          const SizedBox(width: 10),
          Flexible(child: Text(money(entry.amount, signed: true),
            textAlign: TextAlign.right,
            style: TextStyle(
              color: credit ? context.colors.green : context.colors.ink, fontWeight: FontWeight.w800,
              fontSize: 15, fontFeatures: amountFeatures,
            ))),
        ]),
      ),
    );
  }
}

class StatementCard extends StatelessWidget {
  const StatementCard({
    super.key, required this.statement, required this.hidden,
    required this.onRemove, required this.onReview,
  });
  final Statement statement;
  final bool hidden;
  final VoidCallback? onRemove, onReview;

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(color: context.colors.muted, fontSize: 13, height: 1.4);
    return SurfaceCard(child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          BankBadge(bank: statement.bank),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(statement.bank.label, style: Theme.of(context).textTheme.titleMedium),
            Text(statement.filename, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
          ])),
          IconButton(
            tooltip: 'Remove statement',
            onPressed: onRemove,
            color: context.colors.muted,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 12, right: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Divider(),
            const SizedBox(height: 10),
            Text(statement.periodLabel, style: TextStyle(color: context.colors.ink, fontWeight: FontWeight.w700, fontSize: 13)),
            Text('${statement.records.length} transactions'
              '${statement.suppliedPeriod ? '' : ' · dates from transactions'}'
              '${hidden ? ' · Hidden from register' : ''}', style: small),
            if (statement.importNotes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: context.colors.sand, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: context.colors.amber),
                  const SizedBox(width: 8),
                  Expanded(child: Text(statement.importNotes, style: TextStyle(color: context.colors.amber, fontSize: 13))),
                ]),
              ),
            ],
            if (statement.needsReview) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onReview,
                icon: const Icon(Icons.find_in_page_outlined, size: 18),
                label: const Text('Review unreadable entries'),
              ),
            ],
          ]),
        ),
      ]),
    ));
  }
}

class PasswordDialog extends StatefulWidget {
  const PasswordDialog({super.key, required this.wrong});

  /// Whether the last password entered did not open the PDF.
  final bool wrong;

  @override
  State<PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<PasswordDialog> {
  final password = TextEditingController();
  var hidden = true;

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  void open() {
    if (password.text.isNotEmpty) Navigator.pop(context, password.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Password-protected PDF'),
    scrollable: true,
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Enter the password your bank set for this statement. The password is not saved. '
          'An unlocked copy of the PDF is kept privately in the app.'),
      const SizedBox(height: 16),
      TextField(
        controller: password,
        autofocus: true,
        obscureText: hidden,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => open(),
        decoration: InputDecoration(
          hintText: 'PDF password',
          errorText: widget.wrong ? 'That password did not open the PDF.' : null,
          errorMaxLines: 2,
          suffixIcon: IconButton(
            tooltip: hidden ? 'Show password' : 'Hide password',
            onPressed: () => setState(() => hidden = !hidden),
            icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          ),
        ),
      ),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: password.text.isEmpty ? null : open, child: const Text('Open')),
    ],
  );
}
