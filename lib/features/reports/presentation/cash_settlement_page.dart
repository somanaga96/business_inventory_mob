import '../../../app_exports.dart';

/// Physical cash custody register. Internal transfers never enter business cash flow.
class CashSettlementPage extends StatefulWidget {
  const CashSettlementPage({super.key, required this.admin});
  final bool admin;

  @override
  State<CashSettlementPage> createState() => _CashSettlementPageState();
}

class _CashSettlementPageState extends State<CashSettlementPage> {
  final register = FirebaseFirestore.instance.collection('cashSettlements');
  bool busy = false;
  String get today {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  String money(int paise) => 'Rs ${(paise / 100).toStringAsFixed(2)}';
  int amount(Map<String, dynamic> data, String key) =>
      (data[key] as num?)?.round() ?? 0;

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to save: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    final date = today;
    if (busy || widget.admin) return;
    int? suggested;
    setState(() => busy = true);
    try {
      final report = (await FirebaseFirestore.instance
          .collection('driverDailyReports').doc('${date}_sales2')
          .get(const GetOptions(source: Source.server))).data();
      const incoming = ['opening', 'sales', 'oldCredit', 'added'];
      const outgoing = ['credit', 'fuel', 'salary', 'food', 'other', 'purchase', 'withdrawal'];
      if (report != null && ['Submitted', 'Approved'].contains(report['status']) &&
          [...incoming, ...outgoing].every((key) => report[key] is num)) {
        suggested = incoming.fold<int>(0, (total, key) => total + amount(report, key)) -
            outgoing.fold<int>(0, (total, key) => total + amount(report, key));
      }
    } catch (_) {
      // Manual entry remains available if the report cannot be retrieved.
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!mounted || date != today) return;
    String counted = '', returned = '', notes = '';
    String expected = suggested == null ? '' : (suggested / 100).toStringAsFixed(2);
    bool fullHandover = true;
    int? parse(String value, {bool signed = false}) {
      final n = double.tryParse(value);
      return n != null && n.isFinite && (signed || n >= 0) && n.abs() <= 1000000000
          ? (n * 100).round()
          : null;
    }
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final c = parse(counted);
        final h = fullHandover ? c : parse(returned);
        final e = parse(expected, signed: true);
        return AlertDialog(
          title: const Text('Submit cash handover'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(suggested == null
                  ? 'No submitted daily report available. Enter expected cash from your ledger.'
                  : 'Expected cash from today’s daily driver report.'),
              TextFormField(initialValue: expected, readOnly: suggested != null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'Expected driver cash (Rs)'),
                onChanged: (v) => refresh(() => expected = v)),
              TextField(keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Actual cash counted (Rs)'), onChanged: (v) => refresh(() => counted = v)),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Hand over all cash'),
                value: fullHandover, onChanged: (v) => refresh(() {
                  fullHandover = v;
                  returned = counted;
                })),
              if (fullHandover)
                ListTile(contentPadding: EdgeInsets.zero, title: const Text('Cash handed to admin'), trailing: Text(h == null ? '—' : money(h)))
              else
                TextFormField(initialValue: returned, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Cash handed to admin (Rs)'), onChanged: (v) => refresh(() => returned = v)),
              TextField(decoration: const InputDecoration(labelText: 'Notes (optional)'), onChanged: (v) => notes = v),
              if (c != null && e != null) Text('Difference: ${money(c - e)}'),
              if (c != null && h != null) Text('Remaining: ${money(c - h)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: c != null && h != null && e != null && h <= c ? () => Navigator.pop(ctx, <String, dynamic>{'counted': c, 'returned': h, 'expected': e, 'notes': notes.trim(), 'expectedSource': suggested == null ? 'manual' : 'dailyReport'}) : null, child: const Text('Submit')),
          ],
        );
      }),
    );
    if (result == null || !mounted || widget.admin) return;
    await perform(() async {
      if (date != today) throw StateError('Date changed. Reopen the form.');
      final ref = register.doc(date);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final old = await tx.get(ref);
        if (old.exists && old.data()?['status'] != 'Rejected') {
          throw StateError('A handover already exists for today.');
        }
        tx.set(ref, {...result, 'date': date, 'status': 'Submitted',
          'revision': amount(old.data() ?? {}, 'revision') + 1,
          'submittedAt': FieldValue.serverTimestamp()});
      });
    });
  }

  Future<void> review(QueryDocumentSnapshot<Map<String, dynamic>> doc, bool approve) async {
    if (!widget.admin) return;
    final data = doc.data();
    String reason = '';
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
      title: Text(approve ? 'Confirm physical cash received' : 'Reject handover'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Cash handed over: ${money(amount(data, 'returned'))}'),
        TextField(decoration: const InputDecoration(labelText: 'Review notes'), onChanged: (v) => refresh(() => reason = v)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: (approve && amount(data, 'counted') == amount(data, 'expected')) || reason.trim().isNotEmpty ? () => Navigator.pop(ctx, true) : null, child: Text(approve ? 'Confirm' : 'Reject')),
      ],
    )));
    if (confirmed != true || !mounted) return;
    await perform(() async {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = (await tx.get(doc.reference)).data();
        if (current == null || current['status'] != 'Submitted' || current['revision'] != data['revision']) {
          throw StateError('Report changed. Refresh and review again.');
        }
        tx.update(doc.reference, {'status': approve ? 'Approved' : 'Rejected', 'reason': reason.trim(), 'reviewedAt': FieldValue.serverTimestamp()});
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.admin ? register.orderBy('date', descending: true) : register.where('date', isEqualTo: today);
    return Scaffold(
      appBar: AppBar(title: const Text('Cash settlement')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: query.snapshots(includeMetadataChanges: true),
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Center(child: Text('Unable to load settlements.'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snapshot.data!.docs;
          final offline = snapshot.data!.metadata.isFromCache;
          return ListView(padding: const EdgeInsets.all(12), children: [
            const Card(child: ListTile(leading: Icon(Icons.swap_horiz), title: Text('Internal cash handover'), subtitle: Text('Physical cash custody only. Business cash flow is unchanged.'))),
            if (offline) const Text('Offline data. Connect before submitting or approving.'),
            if (!widget.admin)
              FilledButton(onPressed: busy || offline || docs.any((d) => d.data()['status'] != 'Rejected') ? null : submit, child: const Text('Submit daily handover')),
            if (docs.isEmpty) const ListTile(title: Text('No handovers recorded')),
            for (final doc in docs)
              Card(child: ExpansionTile(
                initiallyExpanded: doc.data()['date'] == today,
                title: Text('${doc.data()['date']} · ${doc.data()['status']}'),
                subtitle: Text('Handover: ${money(amount(doc.data(), 'returned'))}'),
                children: [
                  for (final field in {'expected': 'Expected cash', 'counted': 'Actual counted', 'returned': 'Cash handed over'}.entries)
                    ListTile(title: Text(field.value), trailing: Text(money(amount(doc.data(), field.key)))),
                  ListTile(title: const Text('Cash difference'), trailing: Text(money(amount(doc.data(), 'counted') - amount(doc.data(), 'expected')))),
                  ListTile(title: const Text('Remaining with driver'), trailing: Text(money(amount(doc.data(), 'counted') - amount(doc.data(), 'returned')))),
                  if (doc.data()['notes']?.toString().isNotEmpty == true) ListTile(title: const Text('Driver notes'), subtitle: Text(doc.data()['notes'].toString())),
                  if (doc.data()['reason']?.toString().isNotEmpty == true) ListTile(title: const Text('Review notes'), subtitle: Text(doc.data()['reason'].toString())),
                  if (widget.admin && doc.data()['status'] == 'Submitted')
                    Padding(padding: const EdgeInsets.all(12), child: Row(children: [
                      Expanded(child: OutlinedButton(onPressed: busy || offline ? null : () => review(doc, false), child: const Text('Reject'))),
                      const SizedBox(width: 8),
                      Expanded(child: FilledButton(onPressed: busy || offline ? null : () => review(doc, true), child: const Text('Approve'))),
                    ])),
                ],
              )),
          ]);
        },
      ),
    );
  }
}
