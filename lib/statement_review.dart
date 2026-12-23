part of 'main.dart';

Future<void> exportDiagnosticFile(
  BuildContext context, {String? statementId, required bool includeCrops}
) async {
  final filename = await local.invokeMethod<String>('exportDiagnostics', {
    if (statementId != null) 'id': statementId,
    'includeCrops': includeCrops,
  });
  if (filename == null) throw StateError('Diagnostics export returned no file');
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Diagnostics ZIP saved'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Find it in Files → On My iPhone → Smart Statement → Diagnostics.'),
          const SizedBox(height: 10),
          SelectableText(filename),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Done')),
      ],
    ),
  );
}

class ReviewItem {
  ReviewItem(Map<Object?, Object?> data)
    : page = data['page'] as int,
      reason = data['reason'] as String,
      day = data['day'] is String ? DateTime.parse(data['day'] as String) : null,
      crop = (data['crop'] as List?)?.cast<num>() ?? const [];

  final int page;
  final String reason;
  final DateTime? day;
  final List<num> crop;

  bool get fullPage => crop.isEmpty;

  Future<Uint8List?> render(String id) => local.invokeMethod<Uint8List>('crop', {
    'id': id, 'page': page, 'crop': crop,
  });
}

class StatementReview extends StatefulWidget {
  const StatementReview({
    super.key, required this.initial, required this.onRefresh, required this.errorText,
  });

  final Statement initial;
  final ValueChanged<Statement> onRefresh;
  final String Function(Object) errorText;

  @override
  State<StatementReview> createState() => _StatementReviewState();
}

class _StatementReviewState extends State<StatementReview> {
  late Statement statement = widget.initial;
  bool busy = false;
  bool exporting = false;
  String? failure;

  Future<void> refresh() async {
    setState(() { busy = true; failure = null; });
    try {
      final result = await local.invokeMapMethod<Object?, Object?>(
        'refreshReview', {'id': statement.id},
      );
      if (result == null) throw StateError('Missing refreshed statement');
      final refreshed = Statement(result);
      widget.onRefresh(refreshed);
      if (mounted) setState(() => statement = refreshed);
    } catch (error) {
      if (mounted) setState(() => failure = widget.errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> export() async {
    final includeCrops = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Export diagnostics ZIP'),
        content: const Text(
          'The report includes error messages, page positions, and masked amount text. '
          'You can add original row images to help troubleshoot. Images can reveal transaction details. '
          'Review the ZIP before attaching it.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Report only')),
          if (statement.reviewItems?.any((item) => !item.fullPage) ?? false)
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Include row images')),
        ],
      ),
    );
    if (includeCrops == null || !mounted) return;
    setState(() { exporting = true; failure = null; });
    try {
      await exportDiagnosticFile(context, statementId: statement.id, includeCrops: includeCrops);
    } catch (error) {
      if (mounted) setState(() => failure = widget.errorText(error));
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = statement.reviewItems;
    return Scaffold(
      appBar: AppBar(title: const Text('Review unreadable entries')),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(20),
          itemCount: 1 + (items?.length ?? 0),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(statement.bank.label, style: Theme.of(context).textTheme.headlineSmall),
                Text(statement.filename, style: TextStyle(color: context.colors.muted)),
                const SizedBox(height: 12),
                if (items == null)
                  const Text('Rescan the saved PDF to locate the unreadable areas.')
                else if (items.isEmpty)
                  const Text('No unreadable entries were found on the rescan.')
                else
                  const Text('Open an item to see it in the original PDF. These entries are excluded from the register totals.'),
                if (items == null || items.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: busy || exporting ? null : refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Rescan saved PDF'),
                  ),
                ],
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: busy || exporting ? null : export,
                  icon: const Icon(Icons.folder_zip_outlined),
                  label: const Text('Export diagnostics ZIP'),
                ),
                if (busy) const ImportProgress(label: 'Reviewing the PDF on device…'),
                if (exporting) const ImportProgress(label: 'Creating diagnostics ZIP…'),
                if (failure != null) Text(failure!, style: TextStyle(color: context.colors.red)),
                const SizedBox(height: 16),
              ]);
            }
            final item = items![index - 1];
            final day = item.day;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SurfaceCard(
                child: ListTile(
                  leading: IconTile(icon: Icons.find_in_page_outlined, foreground: context.colors.amber, background: context.colors.sand),
                  title: Text(item.fullPage ? 'Page ${item.page + 1}' :
                    'Row ${index} · Page ${item.page + 1}${day == null ? '' : ' · ${dateLabel(day)}'}'),
                  subtitle: Text(item.reason),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute<void>(
                    builder: (_) => ReviewPreview(item: item, statementId: statement.id),
                  )),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class ReviewPreview extends StatefulWidget {
  const ReviewPreview({super.key, required this.item, required this.statementId});
  final ReviewItem item;
  final String statementId;

  @override
  State<ReviewPreview> createState() => _ReviewPreviewState();
}

class _ReviewPreviewState extends State<ReviewPreview> {
  late final image = widget.item.render(widget.statementId);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Original PDF · Page ${widget.item.page + 1}')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.item.reason, style: TextStyle(color: context.colors.muted)),
          const SizedBox(height: 8),
          Expanded(
            child: SurfaceCard(
              child: FutureBuilder<Uint8List?>(
                future: image,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final bytes = snapshot.data;
                  if (bytes == null) return const Center(child: Text('Could not render this part of the PDF.'));
                  return InteractiveViewer(
                    maxScale: 10,
                    child: Center(child: Image.memory(bytes, semanticLabel: 'Original statement area')),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('Pinch to zoom', style: TextStyle(color: context.colors.muted)),
        ]),
      ),
    ),
  );
}
