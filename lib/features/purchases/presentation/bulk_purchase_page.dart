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
  _Item(this.name, int qty, double rate): quantity = TextEditingController(text: qty.toString()), price = TextEditingController(text: rate.toString());
  final String name;
  final TextEditingController quantity, price;
  Product? product;
  bool remember = false;
  void dispose() { quantity.dispose(); price.dispose(); }
}
class _BulkPurchasePageState extends State<BulkPurchasePage> {
  final rows = <_Item>[];
  final images = <Uint8List>[];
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
    subscription = widget.controller.products.listen((p) { if (mounted) setState(() => catalog = p); });
  }
  @override
  void dispose() {
    subscription?.cancel();
    for (final r in rows) { r.dispose(); }
    supplier.dispose(); bill.dispose(); expected.dispose(); manual.dispose();
    super.dispose();
  }
  void message(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  String clean(String s) => s.replaceFirst(RegExp(r'\s+\d+(?:\.\d+)?\s*/-.*$'), '').trim();
  void add(String name, int qty, double rate) {
    final row = _Item(name, qty, rate);
    final matches = Product.exactMatches(catalog, clean(name));
    if (matches.length == 1) row.product = matches.single;
    rows.add(row);
  }
  Future<void> scan() async {
    final files = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true, withData: true);
    if (files == null || !mounted) return;
    setState(() => busy = true);
    final reader = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      for (final file in files.files) {
        if (file.path == null) continue;
        final result = await reader.processImage(InputImage.fromFilePath(file.path!));
        if (!mounted) return;
        if (file.bytes != null) images.add(file.bytes!);
        raw += '\n' + result.text;
        final elements = result.blocks.expand((b) => b.lines).expand((l) => l.elements).toList()
          ..sort((a,b) => a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy));
        final groups = <List<TextElement>>[];
        for (final e in elements) {
          if (groups.isEmpty || (groups.last.first.boundingBox.center.dy-e.boundingBox.center.dy).abs() > e.boundingBox.height*.65) {
            groups.add([e]);
          } else { groups.last.add(e); }
        }
        for (final g in groups) {
          g.sort((a,b) => a.boundingBox.left.compareTo(b.boundingBox.left));
          final m = RegExp(r'^\s*\d+\s+(.+?)\s+(\d+(?:\.\d+)?)\s+(\d+)\s+(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s*$').firstMatch(g.map((e)=>e.text).join(' ').replaceAll(',', ''));
          if (m == null) continue;
          final rate = double.parse(m[4]!);
          final count = rate > 0 ? double.parse(m[5]!)/rate : 0;
          add(m[1]!, (count-count.round()).abs()<.01 ? count.round() : 0, rate);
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
  double get total => rows.fold(0.0,(s,r)=>s+(int.tryParse(r.quantity.text)??0)*(double.tryParse(r.price.text)??0));
  Future<void> save() async {
    final target=double.tryParse(expected.text);
    if(rows.isEmpty || supplier.text.trim().isEmpty || bill.text.trim().isEmpty || target==null || !target.isFinite || !total.isFinite || (target-total).abs()>.01 || rows.any((r)=>r.product==null || (int.tryParse(r.quantity.text)??0)<=0 || (double.tryParse(r.price.text)??0)<=0)){
      message('Resolve all items and enter valid quantities, prices, supplier, bill number and matching bill total.');return;
    }
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Confirm purchase'),content:const Text('Confirm all bill rows are included and quantities and prices are in inventory units.'),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Save'))]));
    if(ok!=true || !mounted)return;
    setState(()=>busy=true);
    try{
      await widget.controller.recordBulkPurchase(items:rows.map((r)=>(product:r.product!,quantity:int.parse(r.quantity.text),unitPrice:double.parse(r.price.text),alias:r.remember?clean(r.name):'')).toList(),party:supplier.text.trim(),bill:bill.text.trim(),date:date);
      if(mounted){message('Purchase saved');Navigator.pop(context);}
    }catch(e){if(mounted)message('Save failed: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Widget card(_Item r)=>Card(key:ObjectKey(r),child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
    Row(children:[Expanded(child:Text(r.name)),IconButton(onPressed:()=>setState((){rows.remove(r);r.dispose();}),icon:const Icon(Icons.delete_outline))]),
    ProductSearchField(products:catalog,selected:catalog.where((p)=>p.id==r.product?.id).firstOrNull,language:widget.language,labelText:'Inventory product',hintText:'Link existing',subtitle:(p)=>p.name,onSelected:(p)=>setState((){r.product=p;r.remember=true;})),
    if(r.product==null)TextButton(onPressed:()=>create(r),child:const Text('Create product')),
    if(r.product!=null)CheckboxListTile(value:r.remember,onChanged:(v)=>setState(()=>r.remember=v??false),title:const Text('Remember as alias')),
    Row(children:[Expanded(child:TextField(controller:r.quantity,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Inventory qty'),onChanged:(_)=>setState((){}))),const SizedBox(width:12),Expanded(child:TextField(controller:r.price,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Buy price / unit'),onChanged:(_)=>setState((){})))]),
  ])));
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Bulk purchase')),body:SafeArea(child:AbsorbPointer(absorbing:busy,child:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),
    OutlinedButton.icon(onPressed:scan,icon:const Icon(Icons.image_search),label:const Text('Scan bill images')),
    const Text('One supplier bill per save. Check packing conversions and missing OCR rows.'),
    for(final bytes in images)ExpansionTile(title:const Text('Original image'),children:[Image.memory(bytes)]),
    if(raw.isNotEmpty)ExpansionTile(title:const Text('Raw OCR text'),children:[SelectableText(raw)]),
    TextField(controller:supplier,decoration:const InputDecoration(labelText:'Supplier')),
    TextField(controller:bill,decoration:const InputDecoration(labelText:'Bill number')),
    TextButton(onPressed:()async{final d=await showDatePicker(context:context,firstDate:DateTime(2020),lastDate:DateTime(2100),initialDate:date);if(d!=null&&mounted)setState(()=>date=d);},child:Text(date.toString().split(' ').first)),
    const Text('Matched products'),
    for(final r in rows.where((r)=>r.product!=null))card(r),
    const Text('Unmatched products'),
    for(final r in rows.where((r)=>r.product==null))card(r),
    TextField(controller:manual,decoration:const InputDecoration(labelText:'Missing product name')),
    OutlinedButton(onPressed:()=>setState((){if(manual.text.trim().isNotEmpty){add(manual.text.trim(),0,0);manual.clear();}}),child:const Text('Add item manually')),
    TextField(controller:expected,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Printed bill total (exclude previous balance)')),
    Text('Calculated total: Rs '+total.toStringAsFixed(2)),
    FilledButton(onPressed:busy?null:save,child:const Text('Confirm and save all purchases')),
  ]))));
}
