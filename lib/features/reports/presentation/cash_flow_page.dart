import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import 'driver_ledger_page.dart';
import '../../../app_exports.dart';
import 'dart:math' as math;
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class CashFlowPage extends StatefulWidget {
  const CashFlowPage({super.key, required this.controller, this.localHistory});
  final TestLiveShadowSync? localHistory;
  final InventoryController controller;
  @override
  State<CashFlowPage> createState() => _CashFlowPageState();
}
typedef _Movement = ({DateTime at, String kind, String label, int amount, String sourceId});
int _cashCents(dynamic v) => v is num && v.isFinite ? (v * 100).round() : 0;
DateTime? _cashTime(dynamic v) => v is Timestamp ? v.toDate() : null;

({List<_Movement> entries, List<Map<String,dynamic>> checks, bool incomplete, int balance}) calculateCashBalance({required DateTime start, required DateTime now, required int opening, required List<QueryDocumentSnapshot<Map<String,dynamic>>> transactionDocs, required List<QueryDocumentSnapshot<Map<String,dynamic>>> manualDocs}) => _calculateCashBalance(start: start, now: now, opening: opening,
  transactionDocs: transactionDocs.map((doc) => HistoryRecord(doc.id, doc.data())),
  manualDocs: manualDocs.map((doc) => HistoryRecord(doc.id, doc.data())));

({List<_Movement> entries, List<Map<String,dynamic>> checks, bool incomplete, int balance}) _calculateCashBalance({required DateTime start, required DateTime now, required int opening, required Iterable<HistoryRecord> transactionDocs, required Iterable<HistoryRecord> manualDocs}) {
      final entries=<_Movement>[];
      final checks=<Map<String,dynamic>>[];
      var incomplete=false;
      void add(DateTime? at,String kind,String label,int amount,String sourceId){
        if(at!=null&&!at.isBefore(start)&&!at.isAfter(now)&&amount!=0)entries.add((at:at,kind:kind,label:label,amount:amount,sourceId:sourceId));
      }
      for(final doc in transactionDocs){
        final d=doc.data();
        final type='${d['type']??d['recordType']??''}'.trim().toLowerCase();
        final at=_cashTime(d['transactionDate'])??_cashTime(d['createdAt']);
        final exact = d['purchaseAmountPaise'];
        final total = exact is num && '${d['type']}'.toLowerCase() == 'purchase' ? exact.round() : _cashCents(((d['quantity']??d['purchaseQuantity']) as num? ?? 0)*((d['unitPrice']??d['buyPrice']) as num? ?? 0));
        final label='${d['productName']??'Transaction'} · ${d['party']??''}';
        if(type=='sale'){
          if(d['initialPaidAmount'] is num){add(at,'Sales receipts',label,_cashCents(d['initialPaidAmount']),doc.id);}
          else if(d['isCredit']!=true){add(at,'Sales receipts',label,total,doc.id);}
          else if(at!=null&&!at.isBefore(start)){incomplete=true;}
          final payments=d['creditPayments'];
          if(payments is List){for(final payment in payments){if(payment is Map){final paidAt=_cashTime(payment['date']);if(paidAt==null){incomplete=true;}add(paidAt,'Credit collections',label,_cashCents(payment['amount']),doc.id);}}}
        }else if(type=='purchase'){
          add(at,'Purchases',label,-((d['supplierInitialPaidPaise'] as num?)?.round() ?? total),doc.id);
          final payments = d['supplierPayments'];
          if (payments is List) {
            for (final payment in payments) {
              if (payment is Map) { add(_cashTime(payment['date']),'Supplier repayments',label,-((payment['paise'] as num?)?.round() ?? 0),doc.id); }
            }
          }
        }else if(type=='expense'){add(at,'Expenses',label,-total,doc.id);}
      }
      for(final doc in manualDocs){
        final d=doc.data();final at=_cashTime(d['at']);if(at==null||at.isBefore(start))continue;
        if(d['kind']=='Verification'){checks.add(d);continue;}
        final value=(d['amount'] as num?)?.toInt()??0;
        if(d['kind']=='Add cash'||d['kind']=='Withdraw cash'){add(at,d['kind'] as String,'${d['reason']??''}',d['kind']=='Add cash'?value:-value,doc.id);}
      }
      entries.sort((a,b)=>a.at.compareTo(b.at));
      checks.sort((a,b)=>_cashTime(b['at'])!.compareTo(_cashTime(a['at'])!));
      final balance=entries.fold<int>(opening,(v,e)=>v+e.amount);
  return (entries: entries, checks: checks, incomplete: incomplete, balance: balance);
}

class _CashFlowPageState extends State<CashFlowPage> {
  final book = FirebaseFirestore.instance.collection('cashBook').doc('main');
  late final settings = widget.localHistory?.additionalRecords('cashBook', widget.controller.diagnostics, 'Cashbook')
      .map((docs) => (data: docs.where((doc) => doc.id == 'main').firstOrNull?.data(), cached: false)) ??
      widget.controller.financialDocument(book).map((doc) => (data: doc.data(), cached: doc.metadata.isFromCache));
  late final manual = widget.localHistory?.additionalRecords('cashBook/main/entries', widget.controller.diagnostics, 'Cashbook')
      .map((docs) => (docs: docs, cached: false)) ??
      widget.controller.financialCollection(book.collection('entries')).map((snapshot) => (
        docs: snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList(),
        cached: snapshot.metadata.isFromCache));
  late final transactions = widget.localHistory?.reportRecords(widget.controller.diagnostics, 'Cash Flow')
      .map((docs) => (docs: docs, cached: false)) ??
      widget.controller.transactions.map((snapshot) => (
        docs: snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList(),
        cached: snapshot.metadata.isFromCache));
  String tab = 'Overview';

  void selectTab(String name) {
    setState(() {
      tab = name;
      page = 0;
      expandedMovement = null;
    });
  }

  String cumulativeMode = 'Daily';
  String expenseQuery = '';
  DateTimeRange? range;
  DateTimeRange? adjustmentRange;
  String adjustmentFilter = 'All';
  bool busy = false;
  int page = 0;
  String? expandedMovement;
  int cents(dynamic v) => v is num && v.isFinite ? (v * 100).round() : 0;
  String money(int v) {
    final digits = (v.abs() ~/ 100).toString();
    final groups = <String>[];
    var remaining = digits;
    var width = 3;
    while (remaining.length > width) {
      groups.insert(0, remaining.substring(remaining.length - width));
      remaining = remaining.substring(0, remaining.length - width);
      width = 2;
    }
    return 'Rs ${v < 0 ? '-' : ''}${[remaining, ...groups].join(',')}.${(v.abs() % 100).toString().padLeft(2, '0')}';
  }
  DateTime day(DateTime d) => DateTime(d.year,d.month,d.day);
  DateTime? time(dynamic v) => v is Timestamp ? v.toDate() : null;
  String date(DateTime d) => '${d.day}/${d.month}/${d.year}';

  Future<void> input(String kind, {int expected = 0}) async {
    String amount = '', reason = '';
    var driverSource = false;
    var withdrawalDate = DateTime.now();
    final trackingStart = kind == 'Withdraw cash' ? time((await book.get()).data()?['start']) : null;
    if (!mounted) return;
    final result = await showDialog<({int amount,String reason,bool driverSource,DateTime at})>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
      final n=double.tryParse(amount);
      final valid=n!=null && n.isFinite && n>=0 && n<=1000000000 && (kind=='Opening'||kind=='Verification'||(n>0&&reason.trim().isNotEmpty));
      return AlertDialog(title:Text(kind),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(kind=='Withdraw cash') RadioGroup<bool>(groupValue: driverSource, onChanged: (v) { if(v != null) refresh(() => driverSource = v); }, child: const Column(children: [RadioListTile(value: false, title: Text('Overall business cash')), RadioListTile(value: true, title: Text('Driver cash'))])),
        if(kind=='Withdraw cash') TextButton.icon(onPressed: () async {
          final picked = await showDatePicker(context: ctx, initialDate: withdrawalDate, firstDate: day(trackingStart ?? DateTime(2020)), lastDate: DateTime.now());
          if (picked != null) refresh(() => withdrawalDate = picked);
        }, icon: const Icon(Icons.calendar_today_outlined), label: Text('Withdrawal date: ${date(withdrawalDate)}')),
        if(kind=='Opening') const Text('Count your cash now. Only later transactions will be included.'),
        if(kind=='Verification') Text('Calculated: ${money(expected)}. Verification does not change the balance.'),
        TextField(keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount (Rs)'),onChanged:(v)=>refresh(()=>amount=v)),
        TextField(decoration:const InputDecoration(labelText:'Reason / notes'),onChanged:(v)=>refresh(()=>reason=v)),
      if(kind=='Withdraw cash') Text(driverSource ? 'Deducts from overall business and driver cash.' : 'Deducts from overall business only.'),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:valid?()=>Navigator.pop(ctx,(amount:cents(n),reason:reason.trim(),driverSource:driverSource,at:withdrawalDate)):null,child:const Text('Save'))]);
    }));
    if(result==null||!mounted||busy)return;
    setState(()=>busy=true);
    try{
      if(kind=='Opening'){
        await FirebaseFirestore.instance.runTransaction((tx) async {
          if((await tx.get(book)).exists)throw StateError('Already initialized');
          tx.set(book,{'opening':result.amount,'start':FieldValue.serverTimestamp(),'note':result.reason});
        });
      }else{
        await book.collection('entries').add({'kind':kind,'amount':result.amount,'reason':result.reason,if(kind=='Withdraw cash')'driverSource':result.driverSource,'at':kind=='Withdraw cash' && day(result.at)!=day(DateTime.now()) ? Timestamp.fromDate(DateTime(result.at.year,result.at.month,result.at.day,23,59,59)) : FieldValue.serverTimestamp(),if(kind=='Withdraw cash')'createdAt':FieldValue.serverTimestamp(),if(kind=='Verification')'expected':expected});
      }
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error is FirebaseException ? 'Unable to save cash record: ${error.code}' : error is StateError ? 'Cash book already initialized. Reopen Cash Flow.' : 'Unable to save cash record')));
    }finally{if(mounted)setState(()=>busy=false);}
  }
  bool editable(_Movement e) => ['Add cash', 'Withdraw cash', 'Expenses'].contains(e.kind);

  Future<void> changeMovement(_Movement e, {required bool remove}) async {
    if (busy || !editable(e)) return;
    final isExpense = e.kind == 'Expenses';
    final ref = isExpense
        ? FirebaseFirestore.instance.collection('transactions').doc(e.sourceId)
        : book.collection('entries').doc(e.sourceId);
    final original = await ref.get(const GetOptions(source: Source.server));
    if (!mounted) return;
    var driverSource = original.data()?['driverSource'] == true;
    final originalSource = driverSource;
    var withdrawalDate = e.at;
    final trackingStart = e.kind == 'Withdraw cash' ? time((await book.get()).data()?['start']) : null;
    if (!mounted) return;
    final amount = TextEditingController(text: (e.amount.abs() / 100).toStringAsFixed(2));
    final reason = TextEditingController(text: e.label);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(remove ? 'Delete transaction?' : 'Edit transaction'),
        content: remove
            ? Text('Remove ${e.kind} of ${money(e.amount.abs())}? Cash balance will change by ${money(-e.amount)}.')
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Text(e.kind),
                if(e.kind == 'Withdraw cash') RadioGroup<bool>(groupValue: driverSource, onChanged: (v) { if(v != null) refresh(() => driverSource = v); }, child: const Column(children: [RadioListTile(value: false, title: Text('Overall business cash')), RadioListTile(value: true, title: Text('Driver cash'))])),
                if(e.kind == 'Withdraw cash') TextButton.icon(onPressed: () async {
                  final picked = await showDatePicker(context: ctx, initialDate: withdrawalDate, firstDate: day(trackingStart ?? DateTime(2020)), lastDate: DateTime.now());
                  if (picked != null) refresh(() => withdrawalDate = picked);
                }, icon: const Icon(Icons.calendar_today_outlined), label: Text('Withdrawal date: ${date(withdrawalDate)}')),
                TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount (Rs)')),
                TextField(controller: reason, decoration: const InputDecoration(labelText: 'Description')),
              ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(remove ? 'Delete' : 'Save')),
        ],
      )),
    );
    final value = double.tryParse(amount.text);
    final description = reason.text.trim();
    amount.dispose();
    reason.dispose();
    if (confirmed != true || !mounted || busy) return;
    if (!remove && (value == null || !value.isFinite || value <= 0 || value > 1000000000 || description.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid amount and description.')));
      return;
    }
    setState(() => busy = true);
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(ref);
        final data = snap.data();
        if (data == null) throw StateError('Transaction no longer exists.');
        if (isExpense) {
          if (data['type'] != 'Expense' || _cashCents(((data['quantity'] as num?) ?? 0) * ((data['unitPrice'] as num?) ?? 0)) != e.amount.abs()) throw StateError('Expense changed. Reload first.');
        } else if (data['kind'] != e.kind || data['amount'] != e.amount.abs() || (data['driverSource'] == true) != originalSource || data['at'] != original.data()?['at']) {
          throw StateError('Cash record changed. Reload first.');
        }
        if (remove) {
          tx.delete(ref);
        } else {
          tx.update(ref, isExpense
              ? {'productName': description, 'quantity': 1, 'unitPrice': cents(value!) / 100, 'updatedAt': FieldValue.serverTimestamp()}
              : {'reason': description, 'amount': cents(value!), if(e.kind == 'Withdraw cash') 'driverSource': driverSource, if(e.kind == 'Withdraw cash' && day(withdrawalDate) != day(e.at)) 'at': Timestamp.fromDate(day(withdrawalDate) == day(DateTime.now()) ? DateTime.now() : DateTime(withdrawalDate.year, withdrawalDate.month, withdrawalDate.day, 23, 59, 59)), 'updatedAt': FieldValue.serverTimestamp()});
        }
      });
      if (mounted) setState(() => expandedMovement = null);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to change transaction. Reload and try again.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget movementTile(_Movement e) {
    final key = '${e.kind}:${e.sourceId}:${e.at}';
    final canEdit = editable(e);
    final opened = expandedMovement == key;
    return Card(
      child: GestureDetector(
        onHorizontalDragEnd: canEdit ? (details) {
          if ((details.primaryVelocity ?? 0) < 0) {
            setState(() => expandedMovement = key);
          } else {
            setState(() => expandedMovement = null);
          }
        } : null,
        child: Row(children: [
          Expanded(child: ListTile(
            onTap: () {
              if (canEdit) {
                setState(() => expandedMovement = opened ? null : key);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.kind == 'Supplier repayments' ? 'Manage in Supplier Debt' : e.kind == 'Purchases' ? 'Edit in Purchase History' : e.kind == 'Credit collections' ? 'Manage in Credit details' : 'Edit in Order History')));
              }
            },
            title: Text(e.kind),
            subtitle: Text('${e.label}\n${date(e.at)} · ${e.at.hour.toString().padLeft(2, '0')}:${e.at.minute.toString().padLeft(2, '0')}'),
            trailing: Text(money(e.amount), style: TextStyle(color: e.amount > 0 ? Colors.green : Colors.red)),
          )),
          if (opened && canEdit) ...[
            IconButton(tooltip: 'Edit', color: Colors.blue, onPressed: busy ? null : () => changeMovement(e, remove: false), icon: const Icon(Icons.edit_outlined)),
            IconButton(tooltip: 'Delete', color: Colors.red, onPressed: busy ? null : () => changeMovement(e, remove: true), icon: const Icon(Icons.delete_outline)),
          ],
        ]),
      ),
    );
  }

  Future<void> export(List<List<String>> rows) async {
    final format=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[for(final f in ['PDF','Excel','CSV'])ListTile(title:Text(f),onTap:()=>Navigator.pop(ctx,f))])));
    if(format==null||!mounted)return;
    try{
      final List<int> bytes;
      final String ext;
      if(format=='PDF'){
        final pdf=pw.Document();
        pdf.addPage(pw.MultiPage(maxPages:500,build:(_)=>[pw.Text('Cash Flow - $tab'),pw.TableHelper.fromTextArray(headers:rows.first,data:rows.skip(1).map((r)=>r.map((v)=>v.replaceAll(RegExp(r'[^\x20-\x7E]'),'?')).toList()).toList(),cellStyle:const pw.TextStyle(fontSize:8))]));
        bytes=await pdf.save();ext='pdf';
      }else if(format=='Excel'){
        final excel=xlsx.Excel.createExcel();
        for(final r in rows){excel['Cash Flow'].appendRow(r.map((v)=>xlsx.TextCellValue(v)).toList());}
        bytes=excel.encode()??(throw StateError('Export failed'));ext='xlsx';
      }else{
        bytes=utf8.encode(rows.map((r)=>r.map((v){final safe=RegExp(r'^\s*[=+@-]').hasMatch(v)?"'$v":v;return '"${safe.replaceAll('"','""')}"';}).join(',')).join('\r\n'));ext='csv';
      }
      if(!mounted)return;
      await SharePlus.instance.share(ShareParams(files:[XFile.fromData(Uint8List.fromList(bytes),mimeType:format=='PDF'?'application/pdf':format=='Excel'?'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':'text/csv')],fileNameOverrides:['cash_flow.$ext']));
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Export failed')));}
  }
  List<Widget> financialReport(List<HistoryRecord> docs, List<HistoryRecord> manualDocs, DateTime from, DateTime until, {required DateTime trackingStart, required int opening, required List<_Movement> ledgerEntries, required bool balanceReliable}) {
    const labels = ['Purchase value', 'Sales value', 'Business expenses', 'Stock loss', 'Own withdrawals', 'Initial supplier payments', 'Supplier repayments', 'Initial sales receipts', 'Credit collections', 'Cash additions'];
    final groups = <DateTime, List<int>>{};
    final expenses = <_Movement>[];
    final totals = List<int>.filled(labels.length, 0);
    bool inRange(DateTime? at) => at != null && !at.isBefore(from) && at.isBefore(until);
    void add(DateTime at, int kind, int amount) {
      final key = cumulativeMode == 'Monthly' && tab == 'Cumulative' ? DateTime(at.year, at.month) : day(at);
      groups.putIfAbsent(key, () => List<int>.filled(labels.length, 0))[kind] += amount;
      totals[kind] += amount;
    }
    for (final doc in docs) {
      final d = doc.data();
      final at = time(d['transactionDate']) ?? time(d['createdAt']);
      final type = '${d['type'] ?? d['recordType'] ?? ''}'.trim().toLowerCase();
      final kind = switch (type) {'purchase' => 0, 'sale' => 1, 'expense' => 2, 'damage' || 'stolen' => 3, _ => -1};
      if (tab != 'Expenses') {
        if (type == 'purchase' || type == 'sale') {
          final exact = d['purchaseAmountPaise'];
          final value = type == 'purchase' && exact is num ? exact.round() : cents(((d['quantity'] ?? d['purchaseQuantity']) as num? ?? 0) * ((d['unitPrice'] ?? d['buyPrice']) as num? ?? 0));
          if (inRange(at)) {
            if (type == 'purchase') {
              add(at!, 5, (d['supplierInitialPaidPaise'] as num?)?.round() ?? value);
            } else if (d['initialPaidAmount'] is num || d['isCredit'] != true) {
              add(at!, 7, d['initialPaidAmount'] is num ? cents(d['initialPaidAmount']) : value);
            }
          }
          final payments = d[type == 'purchase' ? 'supplierPayments' : 'creditPayments'];
          if (payments is List) {
            for (final payment in payments.whereType<Map>()) {
              final paidAt = time(payment['date']);
              if (inRange(paidAt)) {
                add(paidAt!, type == 'purchase' ? 6 : 8, type == 'purchase' ? (payment['paise'] as num?)?.round() ?? 0 : cents(payment['amount']));
              }
            }
          }
        }
      }
      if (!inRange(at) || kind < 0 || (tab == 'Expenses' && kind != 2)) {
        continue;
      }
      final label = '${d['productName'] ?? 'Expense'}';
      if (tab == 'Expenses' && !label.toLowerCase().contains(expenseQuery.toLowerCase())) {
        continue;
      }
      final exact = d['purchaseAmountPaise'];
      final amount = kind == 0 && exact is num ? exact.round() : cents(((d['purchaseQuantity'] ?? d['quantity']) as num? ?? 0) * ((d['buyPrice'] ?? d['unitPrice']) as num? ?? 0));
      final recordedAt = at!;
      add(recordedAt, kind, amount);
      if (kind == 2) {
        expenses.add((at: recordedAt, kind: 'Expenses', label: label, amount: -amount, sourceId: doc.id));
      }
    }
    for (final doc in manualDocs) {
      final d = doc.data();
      final at = time(d['at']);
      final amount = d['amount'];
      final label = '${d['reason'] ?? 'Withdrawal'}';
      if (tab != 'Expenses' && d['kind'] == 'Add cash' && inRange(at) && amount is num) {
        add(at!, 9, amount.round());
      }
      if (d['kind'] != 'Withdraw cash' || !inRange(at) || amount is! num || amount <= 0 || (tab == 'Expenses' && !label.toLowerCase().contains(expenseQuery.toLowerCase()))) {
        continue;
      }
      final recordedAt = at!;
      add(recordedAt, 4, amount.round());
      expenses.add((at: recordedAt, kind: 'Withdraw cash', label: label, amount: -amount.round(), sourceId: doc.id));
    }
    final dates = groups.keys.toList()..sort((a,b) => b.compareTo(a));
    expenses.sort((a,b) => b.at.compareTo(a.at));
    final expenseTab = tab == 'Expenses';
    final rows = expenseTab
        ? <List<String>>[['Date','Type','Description','Amount'], for (final e in expenses) [date(e.at), e.kind, e.label, money(-e.amount)], ['Total','','',money(totals[2]+totals[4])]]
        : <List<String>>[['Date',...labels], for (final d in dates) [date(d), ...groups[d]!.map(money)], ['Total',...totals.map(money)]];
    final deductions = [totals[5], totals[6], totals[2], totals[4]];
    int cashIn(List<int> values) => values[7] + values[8] + values[9];
    int cashOut(List<int> values) => values[5] + values[6] + values[2] + values[4];
    final theme = Theme.of(context);
    final green = theme.brightness == Brightness.dark ? Colors.green.shade200 : Colors.green.shade900;
    final red = theme.colorScheme.error;
    Widget compact(String label, int amount, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 8),
        Flexible(child: Text(money(amount), textAlign: TextAlign.end, style: TextStyle(color: color, fontWeight: FontWeight.w600))),
      ]),
    );
    Widget heading(String label, Color color) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
    );
    Widget amountCard(String label, int amount, Color color) => Expanded(child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 5),
        FittedBox(fit: BoxFit.scaleDown, child: Text(money(amount), style: TextStyle(color: color, fontSize: 19, fontWeight: FontWeight.bold))),
      ]),
    ));
    int balanceBefore(DateTime boundary) => ledgerEntries.where((e) => e.at.isBefore(boundary)).fold<int>(opening, (v, e) => v + e.amount);
    List<Widget> balances(DateTime first, DateTime last) => [
      if (balanceReliable && !first.isBefore(trackingStart)) ...[
        const Divider(),
        heading('Tracked cash balance (estimated)', theme.colorScheme.primary),
        compact('Opening cash', balanceBefore(first)),
        compact('Closing cash', balanceBefore(last)),
      ] else const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Opening / closing cash unavailable or incomplete for this period.')),
    ];
    List<Widget> breakdown(List<int> v) => [
      heading('Business activity', theme.colorScheme.primary),
      for (final i in [1,0,2,3]) compact(labels[i], v[i]),
      const Divider(),
      heading('Incoming cash', green),
      for (final i in [7,8,9]) compact(labels[i], v[i]),
      compact('Actual cash in', cashIn(v), color: green),
      const Divider(),
      heading('Outgoing cash', red),
      for (final i in [5,6,2,4]) compact(labels[i], v[i]),
      compact('Expenses + withdrawals', v[2]+v[4]),
      compact('Actual cash out', cashOut(v), color: red),
      const Divider(),
      compact('Net cash movement', cashIn(v)-cashOut(v), color: cashIn(v)>=cashOut(v)?green:red),
    ];
    return [
      if (expenseTab) ...[
        TextField(onChanged: (value) => setState(() => expenseQuery = value), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search expenses or withdrawals')),
        Card(child: Column(children: [metric(labels[2], totals[2]), metric(labels[4], totals[4]), metric('Expenses + withdrawals', totals[2]+totals[4])])),
      ] else ...[
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Net cash movement'),
          Text(money(cashIn(totals)-cashOut(totals)), style: theme.textTheme.headlineMedium?.copyWith(color: cashIn(totals)>=cashOut(totals)?green:red, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Row(children: [amountCard('Cash in', cashIn(totals), green), const SizedBox(width: 8), amountCard('Cash out', cashOut(totals), red)]),
          ...balances(from, until),
        ]))),
        heading('Business activity', theme.colorScheme.primary),
        Row(children: [amountCard(labels[1], totals[1], green), const SizedBox(width: 8), amountCard(labels[0], totals[0], theme.colorScheme.primary)]),
        const SizedBox(height: 8),
        Row(children: [amountCard(labels[2], totals[2], red), const SizedBox(width: 8), amountCard(labels[3], totals[3], red)]),
        Card(child: Column(children: [
          ExpansionTile(title: const Text('Incoming cash'), subtitle: Text(money(cashIn(totals)), style: TextStyle(color: green)), childrenPadding: const EdgeInsets.symmetric(horizontal: 12), children: [for (final i in [7,8,9]) compact(labels[i], totals[i])]),
          ExpansionTile(title: const Text('Outgoing cash'), subtitle: Text(money(cashOut(totals)), style: TextStyle(color: red)), childrenPadding: const EdgeInsets.symmetric(horizontal: 12), children: [for (final i in [5,6,2,4]) compact(labels[i], totals[i]), compact('Expenses + withdrawals', totals[2]+totals[4])]),
        ])),
        const Text('Business values include credit. Cash totals use dated payments, independent of tracking start. Legacy payment details may be incomplete.'),
      ],
      if (!expenseTab) Wrap(spacing: 6, children: [
        for (final mode in ['Daily','Monthly','Table','Bar','Pie']) ChoiceChip(label: Text(mode), selected: cumulativeMode == mode, onSelected: (_) => setState(() => cumulativeMode = mode)),
      ]),
      if (expenseTab || cumulativeMode == 'Daily' || cumulativeMode == 'Monthly')
        for (final d in dates) Card(child: ExpansionTile(
          key: PageStorageKey('financial-$tab-$cumulativeMode-$d'),
          title: Text(!expenseTab && cumulativeMode == 'Monthly' ? '${d.month}/${d.year}' : date(d)),
          subtitle: expenseTab ? Text(money(groups[d]![2]+groups[d]![4])) : Text('In: ${money(cashIn(groups[d]!))} · Out: ${money(cashOut(groups[d]!))}'),
          trailing: expenseTab ? null : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(money(cashIn(groups[d]!)-cashOut(groups[d]!)), style: TextStyle(color: cashIn(groups[d]!)>=cashOut(groups[d]!)?green:red, fontWeight: FontWeight.bold)),
            const Icon(Icons.unfold_more, size: 16),
          ]),
          childrenPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          children: [
            if (expenseTab) ...[
              for (final i in [2,4]) metric(labels[i], groups[d]![i]),
              for (final e in expenses.where((e) => day(e.at) == d)) movementTile(e),
            ] else ...[
              ...breakdown(groups[d]!),
              ...balances(d.isBefore(from)?from:d, (cumulativeMode == 'Monthly' ? DateTime(d.year,d.month+1) : DateTime(d.year,d.month,d.day+1)).isAfter(until) ? until : (cumulativeMode == 'Monthly' ? DateTime(d.year,d.month+1) : DateTime(d.year,d.month,d.day+1))),
            ],
          ],
        )),
      if (!expenseTab && cumulativeMode == 'Table') SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(columns: [const DataColumn(label: Text('Date')), for (final label in labels) DataColumn(label: Text(label), numeric: true)], rows: [for (final d in dates) DataRow(cells: [DataCell(Text(date(d))), for (final value in groups[d]!) DataCell(Text(money(value)))])])),
      if (!expenseTab && cumulativeMode == 'Bar') ...[
        for (var i = 0; i < labels.length; i++) ...[
          metric(labels[i], totals[i]),
          LinearProgressIndicator(value: totals.reduce(math.max) > 0 ? (totals[i] / totals.reduce(math.max)).clamp(0.0,1.0).toDouble() : 0.0, color: Colors.primaries[i]),
        ],
      ],
      if (!expenseTab && cumulativeMode == 'Pie') ...[
        const Text('Actual cash outflow breakdown'),
        _CashGraph(values: deductions.map((v) => v.toDouble()).toList(), mode: 'Pie'),
        for (var i = 0; i < deductions.length; i++) ListTile(leading: Icon(Icons.circle, color: Colors.primaries[i]), title: Text(labels[[5,6,2,4][i]]), trailing: Text(money(deductions[i]))),
      ],
      OutlinedButton.icon(onPressed: () => export(rows), icon: const Icon(Icons.download), label: const Text('Export PDF / Excel / CSV')),
    ];
  }

  Widget metric(String label,int value)=>ListTile(dense:true,title:Text(label),trailing:Text(money(value),style:const TextStyle(fontWeight:FontWeight.bold)));
  @override
  Widget build(BuildContext context)=>StreamBuilder<({Map<String, dynamic>? data, bool cached})>(stream:settings,builder:(context,config){
    if(config.hasError)return Center(child:Text('Unable to load cash book: ${config.error is FirebaseException ? (config.error as FirebaseException).code : config.error}'));
    if(!config.hasData)return const Center(child:CircularProgressIndicator());
    if(config.data!.data == null){
      return ResponsivePage(children:[const Text('Cash Flow',style:TextStyle(fontSize:29,fontWeight:FontWeight.bold)),const Text('Set your current physical cash once.'),if(config.data!.cached) const Text('Checking server. Saving requires an internet connection and will not overwrite an existing opening balance.'),FilledButton(onPressed:busy?null:()=>input('Opening'),child:const Text('Set opening balance'))]);
    }
    final start=time(config.data!.data!['start']);
    if(start==null)return const Center(child:Text('Waiting for opening balance confirmation'));
    final opening=(config.data!.data!['opening'] as num).toInt();
    return StreamBuilder<({List<HistoryRecord> docs, bool cached})>(stream:transactions,builder:(context,tx)=>StreamBuilder<({List<HistoryRecord> docs, bool cached})>(stream:manual,builder:(context,records){
      if(tx.hasError||records.hasError)return const Center(child:Text('Unable to load cash movements'));
      if(!tx.hasData||!records.hasData)return const Center(child:CircularProgressIndicator());
      final now=DateTime.now();
      final ledger = _calculateCashBalance(start: start, now: now, opening: opening, transactionDocs: tx.data!.docs, manualDocs: records.data!.docs);
      final entries = ledger.entries, checks = ledger.checks;
      final incomplete = ledger.incomplete, balance = ledger.balance;
      final trackingDay=day(start);
      final isToday=range == null || (day(range!.start) == day(now) && day(range!.end) == day(now));
      final requestedFrom=range?.start??day(now),end=range?.end??day(now);
      final reporting = tab == 'Expenses' || tab == 'Cumulative';
      final unavailable=end.isBefore(trackingDay);
      final from=requestedFrom.isBefore(trackingDay)?trackingDay:requestedFrom;
      final until=DateTime(end.year,end.month,end.day+1);
      final selected=entries.where((e)=>!e.at.isBefore(from)&&e.at.isBefore(until)).toList();
      final periodOpening=entries.where((e)=>e.at.isBefore(from)).fold<int>(opening,(v,e)=>v+e.amount);
      final incoming=selected.where((e)=>e.amount>0).fold<int>(0,(v,e)=>v+e.amount);
      final outgoing=selected.where((e)=>e.amount<0).fold<int>(0,(v,e)=>v-e.amount);
      final daily=<DateTime,({int inc,int out,int close})>{};
      var running=periodOpening;
      for(var d=from;d.isBefore(until);d=DateTime(d.year,d.month,d.day+1)){
        final movements=selected.where((e)=>day(e.at)==d);
        final inc=movements.where((e)=>e.amount>0).fold<int>(0,(v,e)=>v+e.amount);
        final out=movements.where((e)=>e.amount<0).fold<int>(0,(v,e)=>v-e.amount);
        running+=inc-out;daily[d]=(inc:inc,out:out,close:running);
      }
      final categories=<String,int>{};
      for(final e in selected){if(e.amount<0)categories.update(e.kind,(v)=>v-e.amount,ifAbsent:()=>-e.amount);}
      final rows=<List<String>>[['Date','Category','Description','Cash in','Cash out','Balance'],[date(from),'Opening','','','',money(periodOpening)],for(final e in selected)[e.at.toIso8601String(),e.kind,e.label,e.amount>0?money(e.amount):'',e.amount<0?money(-e.amount):'',''],[date(end),'Closing','',money(incoming),money(outgoing),money(running)]];
      final pages=math.max(1,(selected.length/25).ceil()),current=page.clamp(0,math.max(1,(selected.length/25).ceil())-1).toInt();
      return ResponsivePage(children:[
        const Text('Cash Flow',style:TextStyle(fontSize:29,fontWeight:FontWeight.bold)),
        Card(color:primary,child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Overall business cash (estimated)',style:TextStyle(color:Colors.white)),Text(money(balance),style:const TextStyle(color:Colors.white,fontSize:30,fontWeight:FontWeight.bold)),Text('Tracking since ${date(start)}',style:const TextStyle(color:Colors.white))]))),
        if(tab=='Overview') ...[
          Wrap(spacing:8,children:[FilledButton.icon(onPressed:busy?null:()=>input('Add cash'),icon:const Icon(Icons.add),label:const Text('Add cash')),OutlinedButton.icon(onPressed:busy?null:()=>input('Withdraw cash'),icon:const Icon(Icons.remove),label:const Text('Withdraw cash'))]),
          DriverLedgerPage(controller: widget.controller, admin: true, overall: balance),
        ],
        if(incomplete)const Text('Some legacy payment details are missing. Verify and adjust cash.'),
        if(tx.data!.cached||records.data!.cached)const Text('Offline data: balance may be incomplete.'),
        Row(children: [
          IconButton(
            tooltip: 'Previous day',
            icon: const Icon(Icons.chevron_left),
            onPressed: requestedFrom.isAfter(DateTime(2020)) ? () {
              setState(() {
                range = DateTimeRange(
                  start: DateTime(requestedFrom.year, requestedFrom.month, requestedFrom.day - 1),
                  end: DateTime(end.year, end.month, end.day - 1),
                );
                page = 0;
                expandedMovement = null;
              });
            } : null,
          ),
          Expanded(child: OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today),
            label: FittedBox(fit: BoxFit.scaleDown, child: Text('${date(requestedFrom)} - ${date(end)}')),
            onPressed: () async {
              final picked = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2020),
                lastDate: day(now),
                initialDateRange: DateTimeRange(start: requestedFrom, end: end),
              );
              if (picked != null && mounted) {
                setState(() {
                  range = picked;
                  page = 0;
                  expandedMovement = null;
                });
              }
            },
          )),
          IconButton(
            tooltip: 'Next day',
            icon: const Icon(Icons.chevron_right),
            onPressed: end.isBefore(day(now)) ? () {
              setState(() {
                range = DateTimeRange(
                  start: DateTime(requestedFrom.year, requestedFrom.month, requestedFrom.day + 1),
                  end: DateTime(end.year, end.month, end.day + 1),
                );
                page = 0;
                expandedMovement = null;
              });
            } : null,
          ),
        ]),
        if(unavailable && !reporting) const Text('Cash tracking was not active during this period.'),
        Row(
          children: [
            for (final name in ['Overview', 'Cumulative']) ...[
              Expanded(
                child: ChoiceChip(
                  label: Center(child: Text(name, maxLines: 1)),
                  showCheckmark: false,
                  selected: tab == name,
                  onSelected: (_) => selectTab(name),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: PopupMenuButton<String>(
                tooltip: 'More cash flow sections',
                initialValue: tab,
                onSelected: selectTab,
                itemBuilder: (context) => [
                  for (final name in ['Transactions', 'History', 'Analytics', 'Expenses', 'Withdrawals'])
                    CheckedPopupMenuItem<String>(
                      value: name,
                      checked: tab == name,
                      child: Text(name),
                    ),
                ],
                child: Chip(
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          ['Overview', 'Cumulative'].contains(tab) ? 'More' : tab,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 18),
                    ],
                  ),
                  backgroundColor: ['Overview', 'Cumulative'].contains(tab)
                      ? null
                      : Theme.of(context).colorScheme.secondaryContainer,
                ),
              ),
            ),
          ],
        ),
        if(tab=='Withdrawals') ...[
          Card(child: Column(children: [metric('Total withdrawals', selected.where((e) => e.kind == 'Withdraw cash').fold<int>(0, (total, e) => total - e.amount)), metric('Driver cash withdrawals', records.data!.docs.where((doc) => doc.data()['driverSource'] == true && selected.any((e) => e.kind == 'Withdraw cash' && e.sourceId == doc.id)).fold<int>(0, (total, doc) => total + ((doc.data()['amount'] as num?)?.round() ?? 0)))])),
          for(final e in selected.reversed.where((e) => e.kind == 'Withdraw cash')) movementTile(e),
        ],
        if(reporting) ...financialReport(tx.data!.docs, records.data!.docs, requestedFrom, until, trackingStart: start, opening: opening, ledgerEntries: entries, balanceReliable: !incomplete && !tx.data!.cached && !records.data!.cached && !config.data!.cached),
        if(!unavailable && tab=='Overview')...[
          Card(child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(isToday ? "Today's cash summary" : 'Selected period summary', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(requestedFrom == end ? date(requestedFrom) : '${date(requestedFrom)} - ${date(end)}'),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Opening balance'),
                  Text(money(periodOpening), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
                ]),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Cash in'),
                  Text(money(incoming), style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.green, fontWeight: FontWeight.bold)),
                ])),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Cash out'),
                  Text(money(outgoing), style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold)),
                ])),
              ]),
              metric('Net cash movement', incoming-outgoing),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(isToday ? 'Current estimated closing balance' : 'Closing balance', style: TextStyle(color: Theme.of(context).colorScheme.onSecondaryContainer)),
                  Text(money(running), style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Theme.of(context).colorScheme.onSecondaryContainer, fontWeight: FontWeight.bold)),
                ]),
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('View calculation details'),
                children: [
                  metric('Opening balance', periodOpening),
                  metric('Cash in', incoming),
                  for (final entry in categories.entries) metric(entry.key, entry.value),
                  metric('Cash out', outgoing),
                  metric('Closing balance', running),
                  const Padding(padding: EdgeInsets.all(8), child: Text('Receipts and payments are treated as cash. Edits and deletions recalculate the ledger.')),
                ],
              ),
            ]),
          )),

          OutlinedButton(onPressed:busy?null:()=>input('Verification',expected:balance),child:const Text('Verify money in hand')),
          if(checks.isNotEmpty)Card(child:Column(children:[ListTile(title:const Text('Last verification'),subtitle:Text(time(checks.first['at'])!.toString())),metric('Actual cash',(checks.first['amount'] as num).toInt()),metric('Difference at verification',(checks.first['amount'] as num).toInt()-(checks.first['expected'] as num).toInt())])),
        ],
        if(!unavailable && tab=='Transactions')...[
          Card(child: ExpansionTile(title: const Text('Driver transactions today'), children: [DriverLedgerPage(controller: widget.controller, admin: true, category: 'All')])),
          Row(children:[IconButton(onPressed:current>0?()=>setState(()=>page=current-1):null,icon:const Icon(Icons.chevron_left)),Expanded(child:Text('Page ${current+1} of $pages',textAlign:TextAlign.center)),IconButton(onPressed:current+1<pages?()=>setState(()=>page=current+1):null,icon:const Icon(Icons.chevron_right))]),
          for(final e in selected.reversed.skip(current*25).take(25)) movementTile(e),
        ],
        if(!unavailable && tab=='History')for(final e in daily.entries.toList().reversed)Card(child:ExpansionTile(title:Text(date(e.key)),subtitle:Text('Closing ${money(e.value.close)}'),children:[metric('Opening',e.value.close-e.value.inc+e.value.out),metric('Cash in',e.value.inc),metric('Cash out',e.value.out),for(final m in selected.where((m)=>day(m.at)==e.key))ListTile(title:Text(m.label),subtitle:Text(m.kind),trailing:Text(money(m.amount)))])),
        if(!unavailable && tab=='Analytics')...[
          const Text('Cash inflow vs outflow'),_CashGraph(values:[incoming.toDouble(),outgoing.toDouble()],mode:'Bar'),metric('Cash in',incoming),metric('Cash out',outgoing),
          const Text('Closing balance trend'),_CashGraph(values:daily.values.map((v)=>v.close.toDouble()).toList(),mode:'Trend'),
          const Text('Cash outflow breakdown'),_CashGraph(values:categories.values.map((v)=>v.toDouble()).toList(),mode:'Pie'),
          for(final e in categories.entries)metric(e.key,e.value),
          SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(columns:const [DataColumn(label:Text('Date')),DataColumn(label:Text('In')),DataColumn(label:Text('Out')),DataColumn(label:Text('Closing'))],rows:[for(final e in daily.entries)DataRow(cells:[DataCell(Text(date(e.key))),DataCell(Text(money(e.value.inc))),DataCell(Text(money(e.value.out))),DataCell(Text(money(e.value.close)))])])),
        ],
        if(!unavailable && !reporting) OutlinedButton.icon(onPressed:()=>export(rows),icon:const Icon(Icons.download),label:const Text('Export PDF / Excel / CSV')),
      ]);
    }));
  });
}
class _CashGraph extends StatelessWidget{
  const _CashGraph({required this.values,required this.mode});
  final List<double> values;
  final String mode;
  @override
  Widget build(BuildContext context)=>values.isEmpty?const Text('No data'):SizedBox(height:180,width:double.infinity,child:CustomPaint(painter:_CashPainter(values,mode,Theme.of(context).colorScheme.onSurface)));
}
class _CashPainter extends CustomPainter{
  _CashPainter(this.values,this.mode,this.ink);
  final List<double> values;
  final String mode;
  final Color ink;
  @override
  void paint(Canvas canvas,Size size){
    final paint=Paint();
    if(mode=='Pie'){
      final total=values.fold<double>(0,(v,e)=>v+e);if(total<=0)return;
      var angle=-math.pi/2;
      final rect=Rect.fromCircle(center:size.center(Offset.zero),radius:math.min(size.width,size.height)/2-8);
      for(var i=0;i<values.length;i++){final sweep=values[i]/total*2*math.pi;canvas.drawArc(rect,angle,sweep,true,paint..color=Colors.primaries[i%Colors.primaries.length]);angle+=sweep;}return;
    }
    final high=values.fold<double>(0,(v,e)=>math.max(v,e)),low=values.fold<double>(0,(v,e)=>math.min(v,e));
    final span=high==low?1.0:high-low;
    double y(double v)=>8+(high-v)/span*(size.height-16);
    final step=size.width/values.length;
    canvas.drawLine(Offset(0,y(0)),Offset(size.width,y(0)),paint..color=ink);
    Offset? previous;
    for(var i=0;i<values.length;i++){
      final point=Offset(step*(i+.5),y(values[i]));
      paint.color=mode=='Bar'?(i==0?Colors.green:Colors.red):ink;
      if(mode=='Trend'){if(previous!=null)canvas.drawLine(previous,point,paint..strokeWidth=2);canvas.drawCircle(point,3,paint);previous=point;}
      else{canvas.drawRect(Rect.fromPoints(Offset(point.dx-step*.3,y(0)),Offset(point.dx+step*.3,point.dy)),paint);}
    }
  }
  @override
  bool shouldRepaint(covariant _CashPainter oldDelegate)=>true;
}

class CashBalanceBanner extends StatefulWidget {
  const CashBalanceBanner({super.key, required this.controller, required this.onTap, this.localHistory});
  final TestLiveShadowSync? localHistory;
  final InventoryController controller;
  final VoidCallback onTap;
  @override
  State<CashBalanceBanner> createState() => _CashBalanceBannerState();
}
class _CashBalanceBannerState extends State<CashBalanceBanner> {
  final book = FirebaseFirestore.instance.collection('cashBook').doc('main');
  late final settings = widget.localHistory?.additionalRecords('cashBook', widget.controller.diagnostics, 'Cashbook')
      .map((docs) => (data: docs.where((doc) => doc.id == 'main').firstOrNull?.data(), cached: false)) ??
      widget.controller.financialDocument(book).map((doc) => (data: doc.data(), cached: doc.metadata.isFromCache));
  late final manual = widget.localHistory?.additionalRecords('cashBook/main/entries', widget.controller.diagnostics, 'Cashbook')
      .map((docs) => (docs: docs, cached: false)) ??
      widget.controller.financialCollection(book.collection('entries')).map((snapshot) => (
        docs: snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList(),
        cached: snapshot.metadata.isFromCache));
  late final transactions = widget.localHistory?.dashboardRecords(widget.controller.diagnostics)
      .map((docs) => (docs: docs, cached: false)) ??
      widget.controller.transactions.map((snapshot) => (
        docs: snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList(),
        cached: snapshot.metadata.isFromCache));
  Widget card(String value, String note, {bool negative = false}) {
    final color = negative ? Colors.red : const Color(0xFF22B573);
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: color.withValues(alpha: .035),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: color.withValues(alpha: .22))),
      child: InkWell(onTap: widget.onTap, child: Padding(padding: const EdgeInsets.all(8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Icon(Icons.account_balance_wallet_outlined, color: color), const SizedBox(width: 8), const Expanded(child: Text('Cash in hand', style: TextStyle(fontSize: 14))), Icon(Icons.chevron_right, color: color, size: 16)]),
        const SizedBox(height: 8),
        Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6), decoration: BoxDecoration(color: color.withValues(alpha: .06), borderRadius: BorderRadius.circular(10)), child: FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)))),
        Text(note, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
      ]))),
    );
  }
  @override
  Widget build(BuildContext context) => StreamBuilder<({Map<String, dynamic>? data, bool cached})>(stream: settings, builder: (context, config) {
    if (config.hasError) return card('Unavailable', 'Tap to view cash flow');
    if (!config.hasData) return card('Loading', 'Cash flow');
    if (config.data!.data == null) return card('Set up', config.data!.cached ? 'Checking server' : 'Set opening balance');
    final data = config.data!.data!;
    final start = _cashTime(data['start']);
    final opening = data['opening'];
    if (start == null || opening is! num) return card('Pending', 'Opening balance');
    return StreamBuilder<({List<HistoryRecord> docs, bool cached})>(stream: transactions, builder: (context, tx) => StreamBuilder<({List<HistoryRecord> docs, bool cached})>(stream: manual, builder: (context, records) {
      if (tx.hasError || records.hasError) return card('Unavailable', 'Tap to view cash flow');
      if (!tx.hasData || !records.hasData) return card('Loading', 'Cash flow');
      final ledger = _calculateCashBalance(start: start, now: DateTime.now(), opening: opening.toInt(), transactionDocs: tx.data!.docs, manualDocs: records.data!.docs);
      final cached = config.data!.cached || tx.data!.cached || records.data!.cached;
      return card('Rs ${(ledger.balance / 100).toStringAsFixed(2)}', cached ? 'Offline estimate' : ledger.incomplete ? 'Verify balance' : widget.localHistory != null ? 'SQLite estimate (test)' : 'Estimated balance', negative: ledger.balance < 0);
    }));
  });
}
