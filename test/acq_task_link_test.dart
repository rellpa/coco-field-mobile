// Fase C (doc 195, keputusan owner 2026-11-23): pengajuan akuisisi yang dibuka DARI task DOP membawa
// `dop_task_id` (server memvalidasi task-nya: ada, milik pengirim, masih terbuka, aktivitas AKUISISI);
// pengajuan dari Beranda tidak boleh membawa field itu.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:coco/main.dart';
import 'package:coco/server.dart';
import 'package:coco/session.dart';

void main() {
  const u = SessionUser(id: 7, username: 'plantff');

  AcquisitionDraft d({String taskId = ''}) => AcquisitionDraft(
        petaniId: 'p1',
        petani: 'Petani Uji',
        kampungId: 'k1',
        kampung: 'Kampung Uji',
        tahun: '2023',
        jenisId: 'j1',
        jenis: 'Masyarakat',
        clientSubmissionId: 'e1000000-0000-4000-8000-000000000003',
        taskId: taskId,
      );

  test('payload ACQUISITION: dop_task_id hanya saat dibuka dari task DOP', () {
    final dariBeranda = acquisitionPayload(d(), null, const {}, user: u);
    expect(dariBeranda.containsKey('dop_task_id'), isFalse, reason: 'dari Beranda tanpa dop_task_id');
    expect(dariBeranda['kind'], 'ACQUISITION');

    final dariTask = acquisitionPayload(d(taskId: 'dop-task-uuid-1'), null, const {}, user: u);
    expect(dariTask['dop_task_id'], 'dop-task-uuid-1');
    expect(dariTask['kind'], 'ACQUISITION');
    expect(dariTask['client_submission_id'], 'e1000000-0000-4000-8000-000000000003');
  });

  test('taskId ikut tersimpan di draft (draft lanjutan tetap tahu task-nya)', () {
    final asli = d(taskId: 'dop-task-uuid-2');
    final lagi = AcquisitionDraft.fromJson(jsonDecode(jsonEncode(asli.toJson())));
    expect(lagi.taskId, 'dop-task-uuid-2');
    expect(acquisitionPayload(lagi, null, const {}, user: u)['dop_task_id'], 'dop-task-uuid-2');
    // Draft dari Beranda tetap kosong setelah simpan/baca.
    final biasa = AcquisitionDraft.fromJson(jsonDecode(jsonEncode(d().toJson())));
    expect(biasa.taskId, '');
    expect(acquisitionPayload(biasa, null, const {}, user: u).containsKey('dop_task_id'), isFalse);
  });
}
