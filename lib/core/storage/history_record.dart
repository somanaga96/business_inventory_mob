import 'package:cloud_firestore/cloud_firestore.dart';

class HistoryRecord {
  HistoryRecord(this.id, this._data);
  final String id;
  final Map<String, dynamic> _data;
  Map<String, dynamic> data() => _data;
  DocumentReference<Map<String, dynamic>> get reference =>
      FirebaseFirestore.instance.collection('transactions').doc(id);
}

List<HistoryRecord> historyRange(
  Iterable<HistoryRecord> records, DateTime from, DateTime to, {
  bool descending = false,
}) {
  final start = Timestamp.fromDate(DateTime(from.year, from.month, from.day));
  final end = Timestamp.fromDate(DateTime(to.year, to.month, to.day + 1));
  final result = records.where((record) {
    final date = record.data()['transactionDate'];
    return date is Timestamp && date.compareTo(start) >= 0 && date.compareTo(end) < 0;
  }).toList();
  result.sort((a, b) {
    final comparison = (a.data()['transactionDate'] as Timestamp)
        .compareTo(b.data()['transactionDate'] as Timestamp);
    if (comparison != 0) return descending ? -comparison : comparison;
    return descending ? b.id.compareTo(a.id) : a.id.compareTo(b.id);
  });
  return result;
}
