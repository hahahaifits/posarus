/// Urutan replay total order (ADR `0006` §5, `rules.md` §20.5).
///
/// Kunci urutan: `(business_date, created_at, type_priority, device_id,
/// event_id)`. Semua waktu ISO-8601 UTC berpresisi milidetik sehingga
/// perbandingan leksikografis = perbandingan kronologis.
library;

import 'staged_event.dart';

/// Prioritas jenis peristiwa saat `created_at` sama.
///
/// Barang masuk (pembelian/koreksi positif/transfer) **sebelum** penjualan,
/// lalu `void_sale` tepat setelah penjualan.
int replayTypePriority(String eventType) {
  switch (eventType) {
    case 'purchase':
    case 'adjustment':
    case 'transfer':
      return 0;
    case 'sale':
      return 1;
    case 'void_sale':
      return 2;
    default:
      throw ArgumentError('event_type tanpa prioritas replay: $eventType');
  }
}

/// True bila [eventType] sudah punya aturan replay pada fase 1 (Q6).
bool isPhaseOneReplayType(String eventType) =>
    eventType == 'sale' || eventType == 'purchase' || eventType == 'void_sale';

/// Pembanding total order replay; negatif bila [a] dijalankan lebih dulu.
int compareStagedEvents(StagedEvent a, StagedEvent b) {
  var result = a.businessDate.compareTo(b.businessDate);
  if (result != 0) return result;
  result = a.createdAt.compareTo(b.createdAt);
  if (result != 0) return result;
  result = replayTypePriority(a.eventType) - replayTypePriority(b.eventType);
  if (result != 0) return result;
  result = a.deviceId.compareTo(b.deviceId);
  if (result != 0) return result;
  return a.eventId.compareTo(b.eventId);
}

/// Mengurutkan [events] dengan [compareStagedEvents] (tanpa mengubah masukan).
List<StagedEvent> sortStagedEventsForReplay(List<StagedEvent> events) =>
    [...events]..sort(compareStagedEvents);
