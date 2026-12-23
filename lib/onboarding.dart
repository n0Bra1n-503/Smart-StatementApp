part of 'main.dart';

typedef SaveBanks = Future<void> Function(Set<Bank>);

class WelcomeFlow extends StatefulWidget {
  const WelcomeFlow({super.key, required this.onSave, required this.errorText});

  final SaveBanks onSave;
  final String Function(Object) errorText;

  @override
  State<WelcomeFlow> createState() => _WelcomeFlowState();
}

class _WelcomeFlowState extends State<WelcomeFlow> {
  final selected = <Bank>{};
  int step = 0;
  bool saving = false;
  String? failure;

  static const pages = [
    (
      'Welcome to Smart Statement',
      'Extract transactions from bank statement PDFs and see them together by date. Search by party, filter by amount, and open the original row to check an entry.',
    ),
    (
      'Check scanned transactions',
      'When a PDF’s text can’t be read directly, the app uses on-device OCR. It can misread dates, names, and amounts or miss rows. Compare scanned entries with the original PDF before updating your register.',
    ),
    (
      'Choose your banks',
      'Select the banks you want in your register. You can change your selection anytime in Settings.',
    ),
  ];

  Future<void> complete() async {
    setState(() { saving = true; failure = null; });
    try {
      await widget.onSave(selected);
    } catch (error) {
      if (mounted) setState(() {
        saving = false;
        failure = widget.errorText(error);
      });
    }
  }

  void select(Bank bank, bool enabled) {
    setState(() {
      failure = null;
      if (enabled) {
        selected.add(bank);
      } else {
        selected.remove(bank);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final page = pages[step];
    final last = step == pages.length - 1;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Row(children: [
                  if (step > 0)
                    IconButton(
                      tooltip: 'Previous step',
                      onPressed: saving ? null : () => setState(() { step--; failure = null; }),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  Expanded(
                    child: Semantics(
                      label: 'Step ${step + 1} of ${pages.length}',
                      child: Row(children: [
                        for (var index = 0; index < pages.length; index++)
                          Expanded(child: Container(
                            height: 4,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: index <= step ? context.colors.accent : context.colors.outline,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          )),
                      ]),
                    ),
                  ),
                ]),
              ),
              Expanded(child: ListView(
                key: ValueKey(step),
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
                children: [
                  OnboardingArt(step: step),
                  const SizedBox(height: 22),
                  Text(page.$1, style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    color: context.colors.ink, fontWeight: FontWeight.w800, letterSpacing: -0.7,
                  )),
                  const SizedBox(height: 9),
                  Text(page.$2, style: TextStyle(color: context.colors.muted, fontSize: 16, height: 1.5)),
                  if (step == 0) ...[
                    const SizedBox(height: 20),
                    const PrivacyNote(text: 'Works offline. Your statements never leave your iPhone.'),
                  ],
                  if (last) ...[
                    const SizedBox(height: 18),
                    BankChoices(selected: selected, onChanged: saving ? null : select),
                  ],
                  if (failure != null) ...[
                    const SizedBox(height: 12),
                    Text(failure!, style: TextStyle(color: context.colors.red)),
                  ],
                ],
              )),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    onPressed: saving || (last && selected.isEmpty)
                        ? null
                        : (last ? complete : () => setState(() => step++)),
                    child: Text(saving ? 'Saving…' : (last ? 'Open register' : 'Continue')),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class BankSettings extends StatefulWidget {
  const BankSettings({
    super.key, required this.initial, required this.onSave, required this.errorText,
  });

  final Set<Bank> initial;
  final SaveBanks onSave;
  final String Function(Object) errorText;

  @override
  State<BankSettings> createState() => _BankSettingsState();
}

class _BankSettingsState extends State<BankSettings> {
  late final selected = Set<Bank>.of(widget.initial);
  bool saving = false;
  String? failure;

  Future<void> save() async {
    setState(() { saving = true; failure = null; });
    try {
      await widget.onSave(selected);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() {
        saving = false;
        failure = widget.errorText(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: ListView(padding: const EdgeInsets.all(22), children: [
            Text('Banks in your register', style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: context.colors.ink, fontWeight: FontWeight.w800,
            )),
            const SizedBox(height: 8),
            Text(
              'Turning a bank off hides its transactions from the register. Its imported statements stay on this device.',
              style: TextStyle(color: context.colors.muted, height: 1.5),
            ),
            const SizedBox(height: 18),
            BankChoices(
              selected: selected,
              onChanged: saving ? null : (bank, enabled) => setState(() {
                failure = null;
                if (enabled) {
                  selected.add(bank);
                } else {
                  selected.remove(bank);
                }
              }),
            ),
            if (failure != null) ...[
              const SizedBox(height: 12),
              Text(failure!, style: TextStyle(color: context.colors.red)),
            ],
            const SizedBox(height: 22),
            const PrivacyNote(text: 'Works offline. Imported PDFs and transaction data stay on your iPhone.'),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: selected.isEmpty || saving ? null : save,
              child: Text(saving ? 'Saving…' : 'Save bank choices'),
            ),
          ]),
        ),
      ),
    ),
  );
}

class BankChoices extends StatefulWidget {
  const BankChoices({super.key, required this.selected, required this.onChanged});

  final Set<Bank> selected;
  final void Function(Bank, bool)? onChanged;

  @override
  State<BankChoices> createState() => _BankChoicesState();
}

class _BankChoicesState extends State<BankChoices> {
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final onChanged = widget.onChanged;
    final found = Bank.values.where((bank) => bank.matches(search.text)).toList();
    return Column(children: [
    Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        autocorrect: false,
        decoration: InputDecoration(
          hintText: 'Search bank',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: search.text.isEmpty ? null : IconButton(
            tooltip: 'Clear bank search',
            onPressed: () => setState(search.clear),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ),
    ),
    if (found.isEmpty)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text('No bank matches “${search.text.trim()}”.', textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.muted)),
      ),
    for (final bank in found)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SurfaceCard(
          child: CheckboxListTile(
            value: selected.contains(bank),
            onChanged: onChanged == null ? null : (value) => onChanged(bank, value ?? false),
            secondary: BankBadge(bank: bank),
            title: Text(bank.label, style: TextStyle(color: context.colors.ink, fontWeight: FontWeight.w800)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          ),
        ),
      ),
    Padding(
      padding: EdgeInsets.only(top: 4),
      child: Text('More banks coming soon', style: TextStyle(color: context.colors.muted)),
    ),
    if (selected.isEmpty)
      Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('Choose at least one bank to continue.',
          textAlign: TextAlign.center, style: TextStyle(color: context.colors.muted)),
      ),
  ]);
  }
}

class OnboardingArt extends StatelessWidget {
  const OnboardingArt({super.key, required this.step});

  final int step;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      height: step == 2 ? 132 : 184,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xff1c1d4a), Color(0xff4448b8)],
        ),
      ),
      child: Center(
        child: switch (step) {
          0 => const Row(mainAxisSize: MainAxisSize.min, children: [
            _IllustratedDocument(icon: Icons.picture_as_pdf_outlined),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 11),
              child: Icon(Icons.arrow_forward_rounded, color: Color(0xffc3c6ff)),
            ),
            _IllustratedDocument(icon: Icons.list_alt_rounded),
          ]),
          1 => const Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
            _IllustratedDocument(icon: Icons.manage_search_rounded),
            Positioned(
              bottom: -9, right: -14,
              child: IconTile(icon: Icons.priority_high_rounded,
                foreground: Color(0xff814918), background: Color(0xffffe4b0)),
            ),
          ]),
          _ => const Row(mainAxisSize: MainAxisSize.min, children: [
            IconTile(icon: Icons.account_balance_outlined, foreground: Color(0xff1c1d4a), background: Color(0xffeaebfa)),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Icon(Icons.add_rounded, color: Color(0xffc3c6ff)),
            ),
            IconTile(icon: Icons.account_balance_wallet_outlined, foreground: Color(0xff1c1d4a), background: Color(0xffeaebfa)),
          ]),
        },
      ),
    ),
  );
}

class _IllustratedDocument extends StatelessWidget {
  const _IllustratedDocument({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 72,
    height: 94,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 24, color: const Color(0xff4448b8)),
      const SizedBox(height: 9),
      for (final width in [44.0, 36.0, 27.0])
        Container(
          width: width, height: 4,
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(color: const Color(0xffe5e7f0), borderRadius: BorderRadius.circular(2)),
        ),
    ]),
  );
}
