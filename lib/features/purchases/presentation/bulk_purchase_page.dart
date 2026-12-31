import '../../../app_exports.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class BulkPurchasePage extends StatefulWidget {
  const BulkPurchasePage({super.key, required this.controller, required this.products, required this.language});
  final InventoryController controller;
  final List<Product> products;
  final ProductNameLanguage language;
  @override
  State<BulkPurchasePage> createState() => _BulkPurchasePageState();
}
class _Item {
  _Item(this.name, int qty, double rate, {this.serial, this.page = 0}): quantity = TextEditingController(text: qty.toString()), price = TextEditingController(text: rate.toString());
  final String name;
  final int? serial;
  final int page;
  final TextEditingController quantity, price;
  Product? product;
  bool remember = false;
  bool selected = false;
  bool expanded = false;
  void dispose() { quantity.dispose(); price.dispose(); }
}
class _BulkPurchasePageState extends State<BulkPurchasePage> {
  final rows = <_Item>[];
  final images = <Uint8List>[];
  final city = TextEditingController(), paidAmount = TextEditingController(), search = TextEditingController();
  String payment = 'Full', payer = 'Admin', filter = 'All';
  final missingSerial = TextEditingController();
  final supplier = TextEditingController(), bill = TextEditingController(), expected = TextEditingController(), manual = TextEditingController();
  DateTime date = DateTime.now();
  bool busy = false;
  String raw = '';
  List<Product> catalog = [];
  StreamSubscription<List<Product>>? subscription;
  @override
  void initState() {
    super.initState();
    catalog = widget.products;
    subscription = widget.controller.products.listen((p) { if (mounted) setState(() { catalog = p; for (final row in rows) { row.product ??= matchProduct(row.name); } }); });
  }
  @override
  void dispose() {
    subscription?.cancel();
    for (final r in rows) { r.dispose(); }
    supplier.dispose(); bill.dispose(); expected.dispose(); manual.dispose(); missingSerial.dispose(); city.dispose(); paidAmount.dispose(); search.dispose();
    super.dispose();
  }
  void message(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  String clean(String s) => s.replaceFirst(RegExp(r'\s+\d+(?:\.\d+)?\s*/-.*$'), '').trim();
  String key(String s) => clean(s).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  Product? matchProduct(String name) {
    final exact = Product.exactMatches(catalog, clean(name));
    if (exact.length == 1) return exact.single;
    if (exact.isNotEmpty) return null;
    final input = key(name);
    if (input.isEmpty) return null;
    final matches = catalog.where((p) => [p.name, ...p.aliases].any((n) {
      final candidate = key(n);
      return candidate.isNotEmpty && (candidate == input ||
        (candidate.split(' ').length >= 2 && input.startsWith('$candidate ')));
    })).toList();
    return matches.length == 1 ? matches.single : null;
  }
  void add(String name, int qty, double rate, {int? serial, int? page}) {
    final row = _Item(name, qty, rate, serial: serial, page: page ?? images.length);
    row.product = matchProduct(name);
    row.selected = row.product != null;
    rows.add(row);
    if (serial != null) {
      rows.sort((a, b) {
        final byPage = a.page.compareTo(b.page);
        return byPage != 0 ? byPage : (a.serial ?? 999999).compareTo(b.serial ?? 999999);
      });
    }
  }
  Future<void> scan() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty || !mounted) return;
    setState(() => busy = true);
    final reader = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      for (final file in files) {
        if (file.path == null) continue;
        final result = await reader.processImage(InputImage.fromFilePath(file.path!));
        if (!mounted) return;
        images.add(await file.readAsBytes());
        raw += '\n${result.text}';
        // Use the printed serial-number column as row anchors and compensate
        // for the slope of each photographed row using the numeric columns.
        final elements = result.blocks.expand((b) => b.lines).expand((l) => l.elements).toList();
        final headers = elements.where((e) => e.text.toUpperCase() == 'ITEM').toList();
        final rates = elements.where((e) => e.text.toUpperCase() == 'RATE').toList();
        final amounts = elements.where((e) => e.text.toUpperCase() == 'AMOUNT').toList();
        final boxes = elements.where((e) => e.text.toUpperCase() == 'BOX').toList();
        if (headers.isEmpty || rates.isEmpty || amounts.isEmpty || boxes.isEmpty) {
          message('Table headers not recognized. Use original image and add items manually.');
          continue;
        }
        final h = headers.first.boundingBox;
        final rateHeader = rates.first.boundingBox;
        final amountHeader = amounts.first.boundingBox;
        final boxHeader = boxes.first.boundingBox;
        final slope = (amountHeader.center.dy - h.center.dy) / (amountHeader.center.dx - h.center.dx);
        double y(TextElement e) => e.boundingBox.center.dy - slope * (e.boundingBox.center.dx - h.center.dx);
        final serials = elements.where((e) => e.boundingBox.center.dx < h.left && y(e) > h.center.dy && RegExp(r'^\d{1,2}$').hasMatch(e.text)).toList()
          ..sort((a,b) => y(a).compareTo(y(b)));
        final rowGap = serials.length > 1 ? (y(serials.last)-y(serials.first))/(serials.length-1) : h.height*1.5;
        for (final serial in serials) {
          final n = int.parse(serial.text);
          if (n < 1 || n > 25) continue;
          final group = elements.where((e) => e.boundingBox.center.dx > serial.boundingBox.right && (y(e)-y(serial)).abs() < rowGap*.43).toList()
            ..sort((a,b)=>a.boundingBox.left.compareTo(b.boundingBox.left));
          final name = group.where((e)=>e.boundingBox.center.dx < boxHeader.left).map((e)=>e.text).join(' ');
          if (name.isEmpty || !RegExp(r'[A-Za-z]').hasMatch(name)) continue;
          double? numericNear(double x, double tolerance) {
            final candidates = group.where((e)=> (e.boundingBox.center.dx-x).abs()<tolerance && double.tryParse(e.text.replaceAll(',', ''))!=null).toList()
              ..sort((a,b)=>(a.boundingBox.center.dx-x).abs().compareTo((b.boundingBox.center.dx-x).abs()));
            return candidates.isEmpty ? null : double.tryParse(candidates.first.text.replaceAll(',', ''));
          }
          final gap = (amountHeader.center.dx-rateHeader.center.dx).abs();
          final rate = numericNear(rateHeader.center.dx,gap*.45) ?? 0;
          final amount = numericNear(amountHeader.center.dx,gap*.45) ?? 0;
          final count = rate > 0 ? amount/rate : 0;
          add(name, count > 0 && (count-count.round()).abs()<.01 ? count.round() : 0, rate, serial: n);
        }
      }
      if (mounted) message('Verify every row against the bill; add missing rows manually.');
    } catch(e) { if(mounted) message('Scan failed: $e'); }
    finally { await reader.close(); if(mounted) setState(()=>busy=false); }
  }
  Future<void> create(_Item row) async {
    final name = TextEditingController(text: clean(row.name)), category = TextEditingController(text:'Other');
    final ok = await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Create product'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:name,decoration:const InputDecoration(labelText:'Name')),
      TextField(controller:category,decoration:const InputDecoration(labelText:'Category')),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Create'))]));
    final n=name.text.trim(), cat=category.text.trim();
    name.dispose(); category.dispose();
    if(ok!=true || n.isEmpty || !mounted)return;
    setState(()=>busy=true);
    try {
      await widget.controller.addProduct(name:n,category:cat,cost:0,quantity:0,threshold:10);
      final ps=await widget.controller.products.firstWhere((p)=>Product.exactMatches(p,n).length==1).timeout(const Duration(seconds:15));
      if(mounted)setState((){catalog=ps;row.product=Product.exactMatches(ps,n).single;row.remember=true;});
    } catch(e){if(mounted)message('Create failed: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  List<int> missingRows(int page) {
    final serials = rows.where((r) => r.page == page).map((r) => r.serial).whereType<int>().toSet();
    if (serials.isEmpty) return [];
    final last = serials.reduce((a, b) => a > b ? a : b);
    return [for (var n = 1; n < last; n++) if (!serials.contains(n)) n];
  }
  List<_Item> get selected => rows.where((r) => r.selected).toList();
  int get totalPaise => selected.fold<int>(0, (runningTotal, r) {
    final price = double.tryParse(r.price.text) ?? 0;
    return runningTotal + (price.isFinite ? ((int.tryParse(r.quantity.text) ?? 0) * price * 100).round() : 0);
  });
  double get total => totalPaise / 100;
  int get paidPaise {
    if (payment == 'Full') return totalPaise;
    if (payment == 'Unpaid') return 0;
    final value = double.tryParse(paidAmount.text);
    return value == null || !value.isFinite ? -1 : (value * 100).round();
  }
  Future<void> save() async {
    if (selected.isEmpty) { message('Select at least one product.'); return; }
    if (supplier.text.trim().isEmpty || city.text.trim().isEmpty || bill.text.trim().isEmpty) {
      message('Enter supplier name, city and bill number.'); return;
    }
    for (final r in selected) {
      final price = double.tryParse(r.price.text);
      if (r.product == null || (int.tryParse(r.quantity.text) ?? 0) <= 0 || price == null || !price.isFinite || price <= 0) {
        message('Verify product ${r.serial ?? rows.indexOf(r)+1}: ${r.name}'); return;
      }
    }
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, update) => AlertDialog(
      title: const Text('Confirm purchase'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${selected.length} selected • ${rows.length-selected.length} ignored'),
        Text('Purchase total: Rs ${total.toStringAsFixed(2)}'),
        DropdownButton<String>(value: payment, isExpanded: true, items: ['Full','Partial','Unpaid'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(), onChanged:(v)=>update(()=>payment=v!)),
        if (payment != 'Unpaid') DropdownButton<String>(value:payer,isExpanded:true,items:['Admin','Driver'].map((v)=>DropdownMenuItem(value:v,child:Text('Paid by $v'))).toList(),onChanged:(v)=>update(()=>payer=v!)),
        if (payment == 'Partial') TextField(controller:paidAmount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount paid'),onChanged:(_)=>update((){})),
        Text('Paid: Rs ${(paidPaise/100).toStringAsFixed(2)}'),
        Text('Supplier debt: Rs ${((totalPaise-paidPaise)/100).toStringAsFixed(2)}'),
        const Text('Ignored products will not be saved.'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:paidPaise<0 || paidPaise>totalPaise || (payment=='Partial' && (paidPaise==0 || paidPaise==totalPaise)) ? null : ()=>Navigator.pop(c,true),child:const Text('Confirm & save'))],
    )));
    if (ok != true || !mounted) return;
    setState(()=>busy=true);
    try {
      await widget.controller.recordBulkPurchase(items:selected.map((r)=>(product:r.product!,quantity:int.parse(r.quantity.text),unitPrice:double.parse(r.price.text),alias:r.remember?clean(r.name):'')).toList(),party:supplier.text.trim(),city:city.text.trim(),bill:bill.text.trim(),date:date,supplierPaidPaise:paidPaise,driverPaidPaise:payer=='Driver'?paidPaise:0);
      if(mounted){message('Purchase saved');Navigator.pop(context);}
    }catch(e){if(mounted)message('Save failed: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Widget card(_Item r)=>Card(key:ObjectKey(r),child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
    CheckboxListTile(value:r.selected,onChanged:(v)=>setState(()=>r.selected=v??false),title:Text(r.selected?'Selected':'Ignored'),controlAffinity:ListTileControlAffinity.leading),
    Text(r.product != null ? 'Matched: ${r.product!.name}' : 'Unmatched', style: const TextStyle(fontWeight: FontWeight.bold)),
    Row(children:[Expanded(child:Text('${r.serial ?? rows.indexOf(r) + 1}. ${r.name}')),IconButton(onPressed:()=>setState((){rows.remove(r);r.dispose();}),icon:const Icon(Icons.delete_outline))]),
    TextButton(onPressed:()=>setState(()=>r.expanded=!r.expanded),child:Text(r.expanded?'Collapse':'Review • ${r.quantity.text} × ${r.price.text}')),
    if(r.expanded) ProductSearchField(products:catalog,selected:catalog.where((p)=>p.id==r.product?.id).firstOrNull,language:widget.language,labelText:'Inventory product',hintText:'Link existing',subtitle:(p)=>p.name,onSelected:(p)=>setState((){r.product=p;r.remember=true;})),
    if(r.expanded && r.product==null)TextButton(onPressed:()=>create(r),child:const Text('Create product')),
    if(r.expanded && r.product!=null)CheckboxListTile(value:r.remember,onChanged:(v)=>setState(()=>r.remember=v??false),title:const Text('Remember as alias')),
    if(r.expanded) Row(children:[Expanded(child:TextField(controller:r.quantity,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Inventory qty'),onChanged:(_)=>setState((){}))),const SizedBox(width:12),Expanded(child:TextField(controller:r.price,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Buy price / unit'),onChanged:(_)=>setState((){})))]),
  ])));
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Bulk purchase')),body:SafeArea(child:AbsorbPointer(absorbing:busy,child:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),
    OutlinedButton.icon(onPressed:scan,icon:const Icon(Icons.image_search),label:const Text('Scan bill images')),
    const Text('One supplier bill per save. Check packing conversions and missing OCR rows.'),
    for(final bytes in images)ExpansionTile(title:const Text('Original image'),children:[Image.memory(bytes)]),
    if(raw.isNotEmpty)ExpansionTile(title:const Text('Raw OCR text'),children:[SelectableText(raw)]),
    TextField(controller:supplier,decoration:const InputDecoration(labelText:'Supplier')),
    TextField(controller:city,decoration:const InputDecoration(labelText:'Supplier city')),
    TextField(controller:bill,decoration:const InputDecoration(labelText:'Bill number')),
    TextButton(onPressed:()async{final d=await showDatePicker(context:context,firstDate:DateTime(2020),lastDate:DateTime(2100),initialDate:date);if(d!=null&&mounted)setState(()=>date=d);},child:Text(date.toString().split(' ').first)),
    Text('Scanned / entered products: ${rows.length}'),
    Text('Matched: ${rows.where((r) => r.product != null).length} | Unmatched: ${rows.where((r) => r.product == null).length}'),
    for (var page = 1; page <= images.length; page++)
      if (missingRows(page).isNotEmpty)
        Text('Image $page: missing serials ${missingRows(page).join(', ')}. Verify against bill.'),
    Text('${selected.length} selected • ${rows.length-selected.length} ignored'),
    Wrap(children:[TextButton(onPressed:()=>setState((){for(final r in rows){r.selected=true;}}),child:const Text('Select all')),TextButton(onPressed:()=>setState((){for(final r in rows){r.selected=false;}}),child:const Text('Clear all'))]),
    TextField(controller:search,decoration:const InputDecoration(labelText:'Search products'),onChanged:(_)=>setState((){})),
    DropdownButton<String>(value:filter,items:['All','Selected','Unmatched'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setState(()=>filter=v!)),
    for (final r in rows.where((r)=>(filter=='All'||(filter=='Selected'&&r.selected)||(filter=='Unmatched'&&r.product==null))&&r.name.toLowerCase().contains(search.text.toLowerCase()))) card(r),
    TextField(controller:manual,decoration:const InputDecoration(labelText:'Missing product name')),
    TextField(controller:missingSerial,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Bill serial (optional, latest image)')),
    OutlinedButton(onPressed:()=>setState((){
      if(manual.text.trim().isNotEmpty){
        final serial = int.tryParse(missingSerial.text);
        if (missingSerial.text.trim().isNotEmpty && (serial == null || serial <= 0 || rows.any((r) => r.page == images.length && r.serial == serial))) {
          message('Enter a valid unused bill serial.');
          return;
        }
        add(manual.text.trim(),0,0,serial:serial);
        manual.clear();
        missingSerial.clear();
      }
    }),child:const Text('Add item manually')),
    TextField(controller:expected,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Printed bill total (optional)'),onChanged:(_)=>setState((){})),
    if(double.tryParse(expected.text)!=null && (double.parse(expected.text)-total).abs()>.01) const Text('Printed total differs from selected total. Saving is allowed.'),
    Text('Calculated total: Rs ${total.toStringAsFixed(2)}'),
    FilledButton(onPressed:busy?null:save,child:const Text('Review selected purchase & payment')),
  ]))));
}
