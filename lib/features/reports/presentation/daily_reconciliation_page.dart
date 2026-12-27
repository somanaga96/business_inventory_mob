import '../../../app_exports.dart';
import '../../../core/services/firestore_diagnostics.dart';
import 'cash_flow_page.dart';
import 'package:pdf/widgets.dart' as pw;

const _fields = <String, String>{
  'opening': 'Opening cash',
  'sales': 'Total sales',
  'credit': 'Today pending credit at closing',
  'oldCredit': 'Old credit collected',
  'fuel': 'Diesel / fuel',
  'salary': 'Driver + helper salary',
  'food': 'Food / nasta',
  'other': 'Other expenses',
  'purchase': 'Stock purchase',
  'withdrawal': 'Own withdrawals',
  'added': 'Other cash added',
  'counted': 'Actual cash counted',
};

int _value(Map<String, dynamic> d, String key) =>
    (d[key] as num?)?.round() ?? 0;
String _money(int amount) => 'Rs ${(amount / 100).toStringAsFixed(2)}';
String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
int _cents(dynamic n) => n is num && n.isFinite ? (n * 100).round() : 0;
DateTime? _time(dynamic n) => n is Timestamp ? n.toDate() : null;
Map<String, dynamic> _totals(Map<String, dynamic> d) {
  final expenses = ['fuel', 'salary', 'food', 'other']
      .fold<int>(0, (total, k) => total + _value(d, k));
  final cash = _value(d, 'sales') - _value(d, 'credit') + _value(d, 'oldCredit');
  final out = expenses + _value(d, 'purchase') + _value(d, 'withdrawal');
  return {...d, 'expenses': expenses, 'cashIn': cash + _value(d, 'added'),
    'cashOut': out, 'closing': _value(d, 'opening') + cash + _value(d, 'added') - out};
}

class DailyReconciliationPage extends StatefulWidget {
  const DailyReconciliationPage({super.key, required this.admin, this.diagnostics});
  final FirestoreDiagnostics? diagnostics;
  final bool admin;
  @override
  State<DailyReconciliationPage> createState() => _DailyReconciliationPageState();
}

class _DailyReconciliationPageState extends State<DailyReconciliationPage> {
  final reports = FirebaseFirestore.instance.collection('driverDailyReports');
  DateTime selected = DateTime.now();
  bool busy = false;
  String? _streamKey;
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _reportStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _eventStream;
  void _ensureStreams() {
    if (_streamKey == key) return;
    _streamKey = key;
    final report = reports.doc(key).snapshots(includeMetadataChanges: true);
    _reportStream = widget.diagnostics?.watch('reconciliationReport', report) ?? report;
    final events = reports.doc(key).collection('events').orderBy('at', descending: true).snapshots();
    _eventStream = widget.diagnostics?.watch('reconciliationEvents', events) ?? events;
  }
  Stream<DocumentSnapshot<Map<String, dynamic>>> get reportStream {
    _ensureStreams();
    return _reportStream!;
  }
  Stream<QuerySnapshot<Map<String, dynamic>>> get eventStream {
    _ensureStreams();
    return _eventStream!;
  }
  Timer? dayTimer;

  @override
  void initState() {
    super.initState();
    if (!widget.admin) {
      dayTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!today && mounted) {
          setState(() => selected = DateTime.now());
        }
      });
    }
  }

  @override
  void dispose() {
    dayTimer?.cancel();
    super.dispose();
  }

  String get key => '${_date(selected)}_sales2';
  bool get today => _date(selected) == _date(DateTime.now());

  Future<void> chooseDate() async {
    final picked = await showDatePicker(context: context, initialDate: selected,
        firstDate: DateTime(2020), lastDate: DateTime.now());
    if (picked != null && mounted) {
      setState(() => selected = picked);
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> edit(Map<String, dynamic>? old) async {
    if (busy || widget.admin || !today) {
      return;
    }
    final reportDate = _date(selected);
    Map<String, dynamic>? initial = old;
    if (old == null) {
      setState(() => busy = true);
      try {
        initial = await actual();
        if (initial['incomplete'] == true) {
          message('Some app records are incomplete. Check all suggested amounts.');
        }
      } catch (_) {
        message('Unable to load suggested amounts. Enter amounts manually.');
      } finally {
        if (mounted) {
          setState(() => busy = false);
        }
      }
    }
    if (!mounted) {
      return;
    }
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => _DriverForm(initial: initial)));
    if (result == null || !mounted) {
      return;
    }
    if (!today || _date(selected) != reportDate) {
      message('The business date changed. Open today’s report again.');
      return;
    }
    await save(old, 'Submitted', '', values: result);
  }

  Future<void> save(Map<String, dynamic>? old, String status, String reason,
      {Map<String, dynamic>? values, Map<String, dynamic>? comparison}) async {
    if (busy) {
      return;
    }
    final reportDate = _date(selected);
    final ref = reports.doc(key);
    final event = ref.collection('events').doc();
    setState(() => busy = true);
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(ref);
        final current = snap.data();
        if (current?['version'] != old?['version'] || snap.exists != (old != null)) {
          throw StateError('Report changed. Reload and retry.');
        }
        final previous = current?['status'];
        final allowed = status == 'Submitted'
            ? !widget.admin && reportDate == _date(DateTime.now()) && (current == null || previous == 'Rejected')
            : widget.admin && ((previous == 'Submitted' && ['Approved', 'Rejected'].contains(status)) ||
                (previous == 'Approved' && status == 'Rejected'));
        if (!allowed) {
          throw StateError('Invalid status transition.');
        }
        final next = <String, dynamic>{
          ...?current, ...?values, 'date': reportDate, 'driverId': 'sales2',
          'status': status, 'reason': reason,
          'version': _value(current ?? {}, 'version') + 1,
          'revision': _value(current ?? {}, 'revision') + (status == 'Submitted' ? 1 : 0),
          'updatedAt': FieldValue.serverTimestamp(),
          if (status == 'Submitted') 'submittedAt': FieldValue.serverTimestamp(),
          if (status == 'Approved') 'approvedAt': FieldValue.serverTimestamp(),
          'comparison': ?comparison,
          if (status != 'Approved') 'comparison': FieldValue.delete(),
        };
        // New documents cannot contain a delete sentinel.
        if (current == null) {
          next.remove('comparison');
        }
        tx.set(ref, next, SetOptions(merge: true));
        tx.set(event, {'status': status, 'reason': reason,
          'actor': widget.admin ? 'admin' : 'sales2',
          'at': FieldValue.serverTimestamp(),
          'revision': next['revision'],
          'values': {for (final k in _fields.keys) k: next[k], 'notes': next['notes']},
          'comparison': ?comparison});
      });
      message('Report $status');
    } catch (e) {
      message('Unable to save report: $e');
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<Map<String, dynamic>> actual() async {
    final db = FirebaseFirestore.instance;
    final book = db.collection('cashBook').doc('main');
    const options = GetOptions(source: Source.server);
    widget.diagnostics?.record('reconciliationSettings', 'get', owner: 'Daily Reconciliation');
    final settings = (await book.get(options)).data();
    widget.diagnostics?.record('reconciliationSettings', 'serverSnapshot', reads: 1, owner: 'Daily Reconciliation');
    widget.diagnostics?.record('reconciliationTransactions', 'get', owner: 'Daily Reconciliation');
    final docs = (await db.collection('transactions').get(options)).docs;
    widget.diagnostics?.record('reconciliationTransactions', 'serverSnapshot', reads: docs.isEmpty ? 1 : docs.length, documents: docs.length, owner: 'Daily Reconciliation');
    widget.diagnostics?.record('reconciliationManual', 'get', owner: 'Daily Reconciliation');
    final manual = (await book.collection('entries').get(options)).docs;
    widget.diagnostics?.record('reconciliationManual', 'serverSnapshot', reads: manual.isEmpty ? 1 : manual.length, documents: manual.length, owner: 'Daily Reconciliation');
    final from = DateTime(selected.year, selected.month, selected.day);
    final until = DateTime(selected.year, selected.month, selected.day + 1);
    final now = DateTime.now();
    final cutoff = until.isBefore(now) ? until.subtract(const Duration(microseconds: 1)) : now;
    bool inside(DateTime? at) => at != null && !at.isBefore(from) && at.isBefore(until) && !at.isAfter(now);
    final result = <String, dynamic>{for (final k in _fields.keys) k: 0};
    var incomplete = false;
    for (final doc in docs) {
      final d = doc.data();
      final at = _time(d['transactionDate']) ?? _time(d['createdAt']);
      final type = '${d['type']}'.toLowerCase();
      final exact = d['purchaseAmountPaise'];
      final amount = type == 'purchase' && exact is num ? exact.round() :
          _cents(((d['quantity'] ?? d['purchaseQuantity']) as num? ?? 0) *
              ((d['unitPrice'] ?? d['buyPrice']) as num? ?? 0));
      void add(String k, int v) => result[k] = _value(result, k) + v;
      if (type == 'sale') {
        if (inside(at)) {
          add('sales', amount);
          final initial = d['initialPaidAmount'];
          if (initial is num) {
            add('credit', amount - _cents(initial));
          } else if (d['isCredit'] == true) {
            incomplete = true;
          }
        }
        final payments = d['creditPayments'];
        if (payments is List) {
          for (final payment in payments) {
            if (payment is Map && inside(_time(payment['date']))) {
              if (inside(at)) {
                add('credit', -_cents(payment['amount']));
              } else {
                add('oldCredit', _cents(payment['amount']));
              }
            }
          }
        }
      } else if (type == 'purchase') {
        if (inside(at)) { add('purchase', (d['supplierInitialPaidPaise'] as num?)?.round() ?? amount); }
        final payments = d['supplierPayments'];
        if (payments is List) {
          for (final payment in payments) {
            if (payment is Map && inside(_time(payment['date']))) { add('purchase', (payment['paise'] as num?)?.round() ?? 0); }
          }
        }
      } else if (inside(at) && type == 'expense') {
        final name = '${d['productName']}'.toLowerCase();
        final category = name.contains('diesel') || name.contains('fuel') ? 'fuel'
            : name.contains('salary') || name.contains('wage') ? 'salary'
            : name.contains('food') || name.contains('nasta') ? 'food' : 'other';
        add(category, amount);
      }
    }
    for (final doc in manual) {
      final d = doc.data();
      if (inside(_time(d['at']))) {
        final k = d['kind'] == 'Withdraw cash' ? 'withdrawal' : d['kind'] == 'Add cash' ? 'added' : null;
        if (k != null) {
          result[k] = _value(result, k) + _value(d, 'amount');
        }
      }
    }
    final start = _time(settings?['start']);
    final totals = _totals(result);
    totals.remove('counted');
    if (start != null && !start.isAfter(from)) {
      final ledger = calculateCashBalance(start: start, now: cutoff,
          opening: _value(settings!, 'opening'), transactionDocs: docs, manualDocs: manual);
      final before = ledger.entries.where((e) => e.at.isBefore(from))
          .fold<int>(_value(settings, 'opening'), (total, e) => total + e.amount);
      totals['opening'] = before;
      totals['closing'] = ledger.balance;
      incomplete = incomplete || ledger.incomplete;
    } else {
      totals.remove('opening');
      totals.remove('closing');
      incomplete = true;
    }
    totals['incomplete'] = incomplete;
    totals['capturedAt'] = Timestamp.now();
    return totals;
  }

  Future<void> review(Map<String, dynamic> data) async {
    setState(() => busy = true);
    Map<String, dynamic> app;
    try {
      app = await actual();
    } catch (e) {
      message('Cannot fetch server comparison: $e');
      return;
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
    if (!mounted) {
      return;
    }
    final decision = await Navigator.of(context).push<({String status, String reason})>(
      MaterialPageRoute(builder: (_) => _Comparison(data: data, app: app,
          actionable: data['status'] == 'Submitted')));
    if (decision != null && mounted) {
      await save(data, decision.status, decision.reason, comparison: app);
    }
  }

  Future<void> share(Map<String, dynamic> data) async {
    if (!widget.admin) {
      return;
    }
    try {
      final pdf = pw.Document();
      final totals = _totals(data);
      pdf.addPage(pw.MultiPage(build: (_) => [
        pw.Header(level: 0, text: 'Daily Driver Report - ${data['date']}'),
        pw.Text('Status: ${data['status']} | Revision: ${data['revision']}'),
        pw.TableHelper.fromTextArray(headers: ['Particulars', 'Amount'],
          data: [for (final e in _fields.entries) [e.value, _money(_value(data, e.key))],
            for (final k in ['expenses', 'cashIn', 'cashOut', 'closing']) [k, _money(_value(totals, k))]]),
        pw.Text('Notes: ${data['notes'] ?? ''}'),
      ]));
      final bytes = await pdf.save();
      if (!mounted) {
        return;
      }
      await SharePlus.instance.share(ShareParams(files: [
        XFile.fromData(bytes, mimeType: 'application/pdf')],
        fileNameOverrides: ['driver_report_${data['date']}.pdf']));
    } catch (e) {
      message('Share failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
    Padding(padding: const EdgeInsets.all(12), child: Row(children: [
      if (widget.admin) IconButton(onPressed: busy ? null : () => setState(() => selected = DateTime(selected.year, selected.month, selected.day - 1)), icon: const Icon(Icons.chevron_left)),
      Expanded(child: OutlinedButton.icon(onPressed: busy || !widget.admin ? null : chooseDate, icon: const Icon(Icons.calendar_today), label: Text(_date(selected)))),
      if (widget.admin) IconButton(onPressed: busy || today ? null : () => setState(() => selected = DateTime(selected.year, selected.month, selected.day + 1)), icon: const Icon(Icons.chevron_right)),
    ])),
    Expanded(child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey(key),
      stream: reportStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Text('Unable to load report: ${snapshot.error}');
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!.data();
        if (data == null) {
          return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('No report for this date'),
            if (!widget.admin && today) FilledButton(onPressed: busy ? null : () => edit(null), child: const Text('Create report')),
          ]));
        }
        final totals = _totals(data);
        return ListView(padding: const EdgeInsets.all(12), children: [
          _SubmittedSummary(data: data, totals: totals),
          if (snapshot.data!.metadata.isFromCache) const Text('Cached report; connect to verify latest status.'),
          if ('${data['reason'] ?? ''}'.trim().isNotEmpty)
            Card(child: ListTile(title: const Text('Admin reason'), subtitle: Text('${data['reason']}'))),
          if ('${data['notes'] ?? ''}'.trim().isNotEmpty)
            Card(child: ListTile(title: const Text('Driver notes'), subtitle: Text('${data['notes']}'))),
          if (!widget.admin && today && data['status'] == 'Rejected') FilledButton(onPressed: busy ? null : () => edit(data), child: const Text('Correct and resubmit')),
          if (widget.admin) FilledButton(onPressed: busy ? null : () => review(data), child: const Text('Compare with live app records')),
          if (widget.admin && data['comparison'] is Map) OutlinedButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _Comparison(data: data, app: Map<String,dynamic>.from(data['comparison'] as Map), actionable: false))), child: const Text('View approved comparison snapshot')),
          if (widget.admin && data['status'] == 'Approved') OutlinedButton(onPressed: busy ? null : () async {
            final reason = await _reason(context, 'Reopen report');
            if (reason != null && mounted) {
              await save(data, 'Rejected', reason);
            }
          }, child: const Text('Reopen with reason')),
          if (widget.admin) OutlinedButton(onPressed: busy ? null : () => share(data), child: const Text('Share PDF')),
          Card(child: ExpansionTile(title: const Text('Revision history'), leading: const Icon(Icons.history), children: [
          StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
            stream: eventStream,
            builder: (context, history) {
              if (history.hasError) {
                return Text('History unavailable: ${history.error}');
              }
              return Column(children: [
                for (final event in history.data?.docs ?? <QueryDocumentSnapshot<Map<String,dynamic>>>[])
                  ExpansionTile(title: Text('${event['status']} · Revision ${event['revision']}'),
                    subtitle: Text('${_time(event['at']) ?? ''} · ${event['actor']}'),
                    children: [Text('${event['reason']}'), for (final e in _fields.entries)
                      ListTile(title: Text(e.value), trailing: Text(_money(_value(Map<String,dynamic>.from(event['values'] as Map), e.key))))]),
              ]);
            }),
          ])),
        ]);
      })),
  ]);
}

String _reportMoney(int paise) {
  final digits = (paise.abs() ~/ 100).toString();
  final tail = digits.length > 3 ? digits.substring(digits.length - 3) : digits;
  var head = digits.length > 3 ? digits.substring(0, digits.length - 3) : '';
  final groups = <String>[tail];
  while (head.isNotEmpty) {
    final start = head.length > 2 ? head.length - 2 : 0;
    groups.insert(0, head.substring(start));
    head = head.substring(0, start);
  }
  return '${paise < 0 ? '-' : ''}₹${groups.join(',')}.${(paise.abs() % 100).toString().padLeft(2, '0')}';
}

class _SubmittedSummary extends StatelessWidget {
  const _SubmittedSummary({required this.data, required this.totals});
  final Map<String, dynamic> data;
  final Map<String, dynamic> totals;

  Widget line(String label, int amount) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Row(children: [
      Expanded(child: Text(label)),
      const SizedBox(width: 8),
      Text(_reportMoney(amount), style: const TextStyle(fontWeight: FontWeight.w600)),
    ]),
  );

  Widget section(String title, IconData icon, int amount, List<String> keys) =>
      Card(child: ExpansionTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(_reportMoney(amount)),
        children: [for (final k in keys) line(_fields[k]!, _value(data, k))],
      ));

  Widget metric(String label, int amount, Color color) => Card(
    child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        const SizedBox(height: 6),
        Text(_reportMoney(amount), style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold)),
      ],
    )),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final green = theme.brightness == Brightness.dark ? Colors.greenAccent : Colors.green.shade800;
    final amber = theme.brightness == Brightness.dark ? Colors.amberAccent : Colors.orange.shade900;
    final status = '${data['status']}';
    final statusColor = status == 'Approved' ? green : status == 'Rejected' ? colors.error : amber;
    final statusLabel = status == 'Submitted' ? 'Pending admin approval' : status;
    final submitted = _time(data['submittedAt']);
    final counted = _value(data, 'counted');
    final expected = _value(totals, 'closing');
    final difference = counted - expected;
    final differenceColor = difference < 0 ? colors.error : green;
    final cashIn = _value(totals, 'cashIn');
    final cashOut = _value(totals, 'cashOut');
    final expenses = _value(totals, 'expenses');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(child: ListTile(
        leading: Icon(status == 'Approved' ? Icons.check_circle_outline : status == 'Rejected' ? Icons.cancel_outlined : Icons.schedule, color: statusColor),
        title: Text(statusLabel, style: TextStyle(color: statusColor, fontWeight: FontWeight.bold)),
        subtitle: Text('Revision ${data['revision']}${submitted == null ? '' : ' · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(submitted))}'}'),
      )),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Actual cash in hand'),
          const SizedBox(height: 4),
          Text(_reportMoney(counted), style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
          const Divider(),
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Expected cash'),
              Text(_reportMoney(expected), style: theme.textTheme.titleMedium),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(difference < 0 ? 'Cash shortage' : difference > 0 ? 'Cash excess' : 'Cash matched'),
              Text(_reportMoney(difference), style: theme.textTheme.titleMedium?.copyWith(color: differenceColor, fontWeight: FontWeight.bold)),
            ])),
          ]),
        ],
      ))),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: metric('Opening cash', _value(data, 'opening'), colors.onSurface)),
        Expanded(child: metric('Total expenses', expenses, colors.onSurface)),
      ]),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: metric('Cash in', cashIn, green)),
        Expanded(child: metric('Cash out', cashOut, colors.error)),
      ]),
      const Padding(padding: EdgeInsets.fromLTRB(8, 12, 8, 4), child: Text('Report breakdown', style: TextStyle(fontWeight: FontWeight.bold))),
      section('Sales & collections', Icons.account_balance_wallet_outlined, cashIn - _value(data, 'added'), ['sales', 'credit', 'oldCredit']),
      section('Business expenses', Icons.receipt_long, expenses, ['fuel', 'salary', 'food', 'other']),
      section('Purchases & transfers', Icons.inventory_2_outlined, _value(data, 'purchase') + _value(data, 'withdrawal') - _value(data, 'added'), ['purchase', 'withdrawal', 'added']),
      if (status == 'Submitted')
        const Padding(padding: EdgeInsets.all(12), child: Text('Report submitted. Awaiting admin review.')),
    ]);
  }
}

Future<String?> _reason(BuildContext context, String title) async {
  var value = '';
  return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(
    builder: (ctx, refresh) => AlertDialog(title: Text(title),
      content: TextField(onChanged: (v) => refresh(() => value = v), decoration: const InputDecoration(labelText: 'Reason (required)')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: value.trim().isEmpty ? null : () => Navigator.pop(ctx, value.trim()), child: const Text('Confirm'))])));
}

class _DriverForm extends StatefulWidget {
  const _DriverForm({this.initial});
  final Map<String,dynamic>? initial;
  @override
  State<_DriverForm> createState() => _DriverFormState();
}
class _DriverFormState extends State<_DriverForm> {
  final form = GlobalKey<FormState>();
  late final inputs = {for (final k in _fields.keys) k: TextEditingController(
    text: widget.initial?[k] == null ? '' : (_value(widget.initial!, k) / 100).toStringAsFixed(2))};
  late final notes = TextEditingController(text: '${widget.initial?['notes'] ?? ''}');
  Map<String,dynamic> get values => {for (final e in inputs.entries) e.key: _cents(double.tryParse(e.value.text)), 'notes': notes.text.trim()};
  @override
  void dispose() {
    for (final c in inputs.values) {
      c.dispose();
    }
    notes.dispose();
    super.dispose();
  }
  static const sections = <String, List<String>>{
    '1. Opening cash': ['opening'],
    '2. Sales and collections': ['sales', 'credit', 'oldCredit'],
    '3. Business expenses': ['fuel', 'salary', 'food', 'other'],
    '4. Purchases and cash transfers': ['purchase', 'withdrawal', 'added'],
    '5. Closing cash': ['counted'],
  };

  bool validAmount(String key) {
    final n = double.tryParse(inputs[key]!.text);
    return n != null && n.isFinite && n >= 0 && n <= 1000000000;
  }

  Widget amountField(String key) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: inputs[key],
      decoration: InputDecoration(
        labelText: _fields[key],
        prefixText: 'Rs ',
        border: const OutlineInputBorder(),
      ),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() {}),
      validator: (_) => validAmount(key) ? null : 'Enter a valid amount',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final totals = _totals(values);
    final complete = inputs.keys.where(validAmount).length;
    final summaries = [
      _money(_value(values, 'opening')),
      _money(_value(totals, 'cashIn') - _value(values, 'added')),
      _money(_value(totals, 'expenses')),
      _money(_value(values, 'purchase') + _value(values, 'withdrawal') - _value(values, 'added')),
      _money(_value(values, 'counted')),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Driver report')),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text('$complete of ${inputs.length} amounts entered'),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: complete / inputs.length),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Review suggested amounts and correct as needed. Enter 0 where not applicable. Count actual cash manually.'),
            ),
            for (final entry in sections.entries.indexed)
              Card(
                child: ExpansionTile(
                  key: PageStorageKey(entry.$2.key),
                  initiallyExpanded: entry.$1 == 0,
                  maintainState: true,
                  leading: Icon(entry.$2.value.every(validAmount)
                      ? Icons.check_circle_outline : Icons.edit_note),
                  title: Text(entry.$2.key),
                  subtitle: Text(
                    '${entry.$2.value.where(validAmount).length}/${entry.$2.value.length} entered',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.$2.value.any(validAmount) ? summaries[entry.$1] : '—',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.unfold_more, size: 18),
                    ],
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  children: [
                    for (final key in entry.$2.value) amountField(key),
                    if (entry.$1 == 1)
                      ListTile(title: const Text('Cash collected'), trailing: Text(summaries[1])),
                    if (entry.$1 == 2)
                      ListTile(title: const Text('Total expenses'), trailing: Text(summaries[2])),
                    if (entry.$1 == 4)
                      ListTile(title: const Text('Expected closing cash'), trailing: Text(_money(_value(totals, 'closing')))),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            TextField(controller: notes, decoration: const InputDecoration(
              labelText: 'Other expenses / cash transfer reason (optional)',
              border: OutlineInputBorder(),
            )),
            const SizedBox(height: 12),
            Card(child: ExpansionTile(
              key: const PageStorageKey('driver-report-summary'),
              initiallyExpanded: true,
              title: const Text('Report summary', style: TextStyle(fontWeight: FontWeight.bold)),
              children: [
              for (final entry in const {
                'expenses': 'Business expenses',
                'cashIn': 'Total cash in',
                'cashOut': 'Total cash out',
                'closing': 'Expected closing cash',
              }.entries)
                ListTile(title: Text(entry.value), trailing: Text(_money(_value(totals, entry.key)))),
              ListTile(
                title: const Text('Counted minus expected'),
                trailing: Text(validAmount('counted')
                    ? _money(_value(values, 'counted') - _value(totals, 'closing'))
                    : 'Not entered'),
              ),
            ])),
            FilledButton(
              onPressed: () {
                final missing = sections.entries.where((e) => !e.value.every(validAmount)).map((e) => e.key).toList();
                if (missing.isNotEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Complete: ${missing.join(', ')}'),
                  ));
                  return;
                }
                if (!form.currentState!.validate()) {
                  return;
                }
                if (_value(values, 'credit') > _value(values, 'sales')) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Today pending credit cannot exceed total sales. Check section 2.')),
                  );
                  return;
                }
                // Driver notes are optional; the admin reviews cash movements and differences.
                Navigator.pop(context, values);
              },
              child: const Text('Submit for approval'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.data, required this.app, required this.actionable});
  final Map<String, dynamic> data, app;
  final bool actionable;

  @override
  Widget build(BuildContext context) {
    final driver = _totals(data);
    final labels = {..._fields, 'expenses': 'Total expenses', 'cashIn': 'Cash in',
      'cashOut': 'Cash out', 'closing': 'Closing cash'}..remove('counted');
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final green = theme.brightness == Brightness.dark ? Colors.greenAccent : Colors.green.shade800;
    final amber = theme.brightness == Brightness.dark ? Colors.amberAccent : Colors.orange.shade900;
    bool matches(String k) => app[k] != null && _value(driver, k) == _value(app, k);
    final matched = labels.keys.where(matches).length;
    final missing = labels.keys.where((k) => app[k] == null).length;
    final different = labels.length - matched - missing;
    final counted = _value(data, 'counted');
    final driverDifference = counted - _value(driver, 'closing');
    final appDifference = app['closing'] == null ? null : counted - _value(app, 'closing');
    final mismatch = app['incomplete'] == true || matched != labels.length || driverDifference != 0;

    Widget amountLine(String label, String amount, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 8),
        Text(amount, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      ]),
    );

    Widget comparisonRow(String k) {
      final available = app[k] != null;
      final same = matches(k);
      final color = !available ? amber : same ? green : colors.error;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(!available ? Icons.help_outline : same ? Icons.check_circle_outline : Icons.error_outline, color: color, size: 16),
            const SizedBox(width: 6),
            Expanded(child: Text(labels[k]!, style: const TextStyle(fontWeight: FontWeight.w500))),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: Text('Driver: ${_reportMoney(_value(driver, k))}', style: theme.textTheme.bodySmall)),
            Expanded(child: Text(available ? 'App: ${_reportMoney(_value(app, k))}' : 'App: Unavailable',
              textAlign: TextAlign.end, style: theme.textTheme.bodySmall?.copyWith(color: color))),
          ]),
          if (available && !same)
            Text('Driver minus app: ${_reportMoney(_value(driver, k) - _value(app, k))}', style: TextStyle(color: color)),
        ]),
      );
    }

    Widget section(String title, List<String> keys, String totalKey) {
      final count = keys.where(matches).length;
      final allMatch = count == keys.length;
      final unavailable = keys.any((k) => app[k] == null);
      return Card(child: ExpansionTile(
        key: PageStorageKey(title),
        initiallyExpanded: !allMatch,
        leading: Icon(allMatch ? Icons.check_circle_outline : Icons.warning_amber_rounded,
          color: allMatch ? green : unavailable ? amber : colors.error),
        title: Text(title),
        subtitle: Text('$count/${keys.length} matched · ${_reportMoney(_value(driver, totalKey))}'),
        children: [for (final k in keys) comparisonRow(k)],
      ));
    }

    Widget metric(String label, String k) => Expanded(child: Card(child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(_reportMoney(_value(driver, k)), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        Text(matches(k) ? 'Matched' : app[k] == null ? 'App unavailable' : 'Different',
          style: theme.textTheme.bodySmall?.copyWith(color: matches(k) ? green : app[k] == null ? amber : colors.error)),
      ]),
    )));

    return Scaffold(
      appBar: AppBar(title: const Text('Review driver report')),
      bottomNavigationBar: actionable ? SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          Expanded(child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: colors.error),
            icon: const Icon(Icons.close),
            label: const Text('Reject'),
            onPressed: () async {
              final reason = await _reason(context, 'Reject report');
              if (reason != null && context.mounted) {
                Navigator.pop(context, (status: 'Rejected', reason: reason));
              }
            },
          )),
          const SizedBox(width: 12),
          Expanded(child: FilledButton.icon(
            icon: const Icon(Icons.check),
            label: const Text('Approve'),
            onPressed: () async {
              final reason = mismatch ? await _reason(context, 'Approve with difference') : '';
              if (reason != null && context.mounted) {
                Navigator.pop(context, (status: 'Approved', reason: reason));
              }
            },
          )),
        ]),
      ) : null,
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Text('${data['date']} · Revision ${data['revision']} · ${data['status']}'),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$matched / ${labels.length} fields matched', style: theme.textTheme.titleLarge?.copyWith(color: matched == labels.length ? green : amber)),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: matched / labels.length, color: green),
            const SizedBox(height: 8),
            Text('$different different · $missing unavailable'),
            if (app['incomplete'] == true)
              Text('Incomplete cash tracking or legacy credit data. Verify manually.', style: TextStyle(color: amber)),
          ],
        ))),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Cash verification', style: theme.textTheme.titleMedium),
            amountLine('Expected cash (app)', app['closing'] == null ? 'Unavailable' : _reportMoney(_value(app, 'closing'))),
            amountLine('Driver expected cash', _reportMoney(_value(driver, 'closing'))),
            amountLine('Actual cash counted', _reportMoney(counted)),
            const Divider(),
            Text(appDifference == null ? 'App cash difference unavailable' : appDifference < 0 ? 'Cash shortage' : appDifference > 0 ? 'Cash excess' : 'Cash matched'),
            if (appDifference != null)
              Text(_reportMoney(appDifference.abs()), style: theme.textTheme.headlineMedium?.copyWith(color: appDifference < 0 ? colors.error : green, fontWeight: FontWeight.bold)),
            amountLine('Counted minus driver expected', _reportMoney(driverDifference), color: driverDifference < 0 ? colors.error : green),
          ],
        ))),
        if (matched != labels.length)
          Card(child: ExpansionTile(
            initiallyExpanded: true,
            leading: Icon(Icons.warning_amber_rounded, color: amber),
            title: const Text('Needs attention'),
            children: [for (final k in labels.keys.where((k) => !matches(k))) comparisonRow(k)],
          )),
        Row(children: [metric('Opening cash', 'opening'), metric('Total sales', 'sales')]),
        Row(children: [metric('Cash in', 'cashIn'), metric('Cash out', 'cashOut')]),
        const Padding(padding: EdgeInsets.all(8), child: Text('Detailed comparison', style: TextStyle(fontWeight: FontWeight.bold))),
        section('Sales & collections', ['sales', 'credit', 'oldCredit'], 'sales'),
        section('Business expenses', ['fuel', 'salary', 'food', 'other', 'expenses'], 'expenses'),
        section('Purchases & transfers', ['purchase', 'withdrawal', 'added'], 'purchase'),
        section('Cash summary', ['opening', 'cashIn', 'cashOut', 'closing'], 'closing'),
        if ('${data['notes'] ?? ''}'.trim().isNotEmpty)
          Card(child: ListTile(title: const Text('Driver notes'), subtitle: Text('${data['notes']}'))),
        if ('${data['reason'] ?? ''}'.trim().isNotEmpty)
          Card(child: ListTile(title: const Text('Admin reason'), subtitle: Text('${data['reason']}'))),
        const Padding(padding: EdgeInsets.all(8), child: Text('Expense categories inferred from recorded names. Pending credit is measured at the selected day cutoff.')),
      ]),
    );
  }
}
