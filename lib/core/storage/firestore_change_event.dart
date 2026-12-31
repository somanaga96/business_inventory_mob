import 'package:cloud_firestore/cloud_firestore.dart';

/// A server journal entry. The journal must be written by trusted backend
/// code, including for legacy clients and physical document deletions.
final class FirestoreChangeEvent {
  FirestoreChangeEvent({
    required this.id,
    required this.collection,
    required this.documentId,
    required this.deleted,
    required this.committedAt,
  }) {
    if ([id, collection, documentId].any((value) => value.isEmpty)) {
      throw ArgumentError('Missing change identity');
    }
  }

  factory FirestoreChangeEvent.fromDocument(
    QueryDocumentSnapshot<Map<String, dynamic>> document,
  ) {
    final data = document.data();
    return FirestoreChangeEvent(
      id: document.id,
      collection: data['collection'] as String,
      documentId: data['documentId'] as String,
      deleted: data['deleted'] as bool,
      committedAt: data['committedAt'] as Timestamp,
    );
  }

  final String id;
  final String collection;
  final String documentId;
  final bool deleted;
  final Timestamp committedAt;

  /// A journal entry is an invalidation, not an authoritative document image.
  /// Re-read the current document, even for deletion events, because delivery
  /// can be out of order and a document may have been recreated.
}
