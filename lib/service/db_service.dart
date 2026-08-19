import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../model/employee_model.dart';

class DbService {
  static Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    await init();
    return _database!;
  }

  Future<void> init() async {
    try {
      _database = await openDatabase(
        join(await getDatabasesPath(), 'employee.db'),
        version: 9,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE person(name TEXT PRIMARY KEY, faceJpg BLOB, templates BLOB, employeeId TEXT, id TEXT, phone TEXT, photo TEXT, shift_time TEXT, face_id TEXT, synced INTEGER DEFAULT 1)',
          );
          await db.execute(
            'CREATE TABLE attendance(id INTEGER PRIMARY KEY AUTOINCREMENT, employeeId TEXT NOT NULL, name TEXT NOT NULL, clockIn TEXT, clockOut TEXT, date TEXT NOT NULL, synced INTEGER DEFAULT 0, created_at TEXT NOT NULL, updated_at TEXT, status TEXT DEFAULT "pending", last_sync_attempt TEXT, sync_error TEXT)',
          );
          await db.execute(
            'CREATE TABLE location_logs(id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, attendance_id TEXT, latitude REAL NOT NULL, longitude REAL NOT NULL, accuracy REAL, speed REAL, heading REAL, altitude REAL, captured_at TEXT NOT NULL, synced INTEGER DEFAULT 0, sync_status INTEGER DEFAULT 0, sync_attempts INTEGER DEFAULT 0, last_error TEXT, created_at TEXT NOT NULL)',
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute(
              'ALTER TABLE person ADD COLUMN synced INTEGER DEFAULT 1',
            );
            await db.execute(
              'CREATE TABLE attendance(id INTEGER PRIMARY KEY AUTOINCREMENT, employeeId TEXT, name TEXT, type TEXT, timestamp TEXT, synced INTEGER)',
            );
          }
          if (oldVersion < 3) {
            await db.execute('ALTER TABLE attendance ADD COLUMN date TEXT');
          }
          if (oldVersion < 4) {
            await db.execute('DROP TABLE attendance');
            await db.execute(
              'CREATE TABLE attendance(id INTEGER PRIMARY KEY AUTOINCREMENT, employeeId TEXT, name TEXT, clockIn TEXT, clockOut TEXT, date TEXT, synced INTEGER DEFAULT 0)',
            );
          }
          if (oldVersion < 5) {
            await db.execute(
              'ALTER TABLE attendance ADD COLUMN created_at TEXT NOT NULL DEFAULT ""',
            );
            await db.execute(
              'ALTER TABLE attendance ADD COLUMN updated_at TEXT',
            );
            await db.execute(
              'ALTER TABLE attendance ADD COLUMN status TEXT DEFAULT "pending"',
            );
            await db.execute(
              'ALTER TABLE attendance ADD COLUMN last_sync_attempt TEXT',
            );
            await db.execute(
              'ALTER TABLE attendance ADD COLUMN sync_error TEXT',
            );
            await db.execute(
              'UPDATE attendance SET created_at = date WHERE created_at = ""',
            );
            await db.execute(
              'UPDATE attendance SET status = "complete" WHERE clockIn IS NOT NULL AND clockOut IS NOT NULL',
            );
            await db.execute(
              'ALTER TABLE attendance ADD CONSTRAINT name_not_null CHECK (name IS NOT NULL)',
            );
          }
          if (oldVersion < 6) {
            await db.execute('ALTER TABLE person ADD COLUMN phone TEXT');
            await db.execute('ALTER TABLE person ADD COLUMN photo TEXT');
            await db.execute('ALTER TABLE person ADD COLUMN shift_time TEXT');
          }
          if (oldVersion < 7) {
            await db.execute(
              'CREATE TABLE location_logs(id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, attendance_id TEXT, latitude REAL NOT NULL, longitude REAL NOT NULL, accuracy REAL, speed REAL, heading REAL, altitude REAL, captured_at TEXT NOT NULL, synced INTEGER DEFAULT 0, sync_status INTEGER DEFAULT 0, sync_attempts INTEGER DEFAULT 0, last_error TEXT, created_at TEXT NOT NULL)',
            );
          }
          if (oldVersion >= 7 && oldVersion < 8) {
            await db.execute(
              'ALTER TABLE location_logs ADD COLUMN sync_status INTEGER DEFAULT 0',
            );
            await db.execute(
              'UPDATE location_logs SET sync_status = CASE WHEN synced = 1 THEN 1 ELSE 0 END',
            );
          }
          if (oldVersion < 9) {
            await db.execute('ALTER TABLE person ADD COLUMN face_id TEXT');
          }
        },
      );
      await cleanUpDuplicateAttendance();
    } catch (e) {
      print('Error initializing database: $e');
      rethrow;
    }
  }

  // *** NEW METHODS FOR SINGLE USER ***

  /// Get the single logged-in user
  Future<EmployeeModel?> getUser() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('person', limit: 1);

    if (maps.isEmpty) {
      return null;
    }

    return EmployeeModel.fromMap(maps.first);
  }

  /// Get person by ID
  Future<EmployeeModel?> getPersonById(String id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'person',
      where: 'id = ?',
      whereArgs: [id],
    );

    if (maps.isEmpty) {
      return null;
    }

    return EmployeeModel.fromMap(maps.first);
  }

  /// Update person data
  Future<void> updatePerson(EmployeeModel person) async {
    final db = await database;
    await db.update(
      'person',
      person.toMap(),
      where: 'id = ?',
      whereArgs: [person.id],
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Get person by faceId
  Future<EmployeeModel?> getPersonByFaceId(String faceId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'person',
      where: 'face_id = ?',
      whereArgs: [faceId],
    );

    if (maps.isEmpty) {
      return null;
    }

    return EmployeeModel.fromMap(maps.first);
  }

  /// Update user faceId
  Future<void> updatePersonFaceId({
    required String name,
    required String faceId,
  }) async {
    final db = await database;
    await db.update(
      'person',
      {'face_id': faceId},
      where: 'name = ?',
      whereArgs: [name],
    );
  }

  /// Update user face data (faceJpg and templates)
  Future<void> updateUserFaceData({
    required String name,
    required Uint8List faceJpg,
    required Uint8List templates,
  }) async {
    final db = await database;
    await db.update(
      'person',
      {'faceJpg': faceJpg, 'templates': templates},
      where: 'name = ?',
      whereArgs: [name],
    );
  }

  /// Check if user exists by name
  Future<bool> userExists(String name) async {
    final db = await database;
    final result = await db.query(
      'person',
      where: 'name = ?',
      whereArgs: [name],
    );
    return result.isNotEmpty;
  }

  // *** EXISTING METHODS (KEEP THESE) ***

  Future<void> insertPerson(
    EmployeeModel person, {
    bool isSynced = true,
  }) async {
    final db = await database;
    await db.insert('person', {
      ...person.toMap(),
      'synced': isSynced ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<String>> getAllPersonNames() async {
    final db = await database;
    final result = await db.query('person', columns: ['name']);
    return result.map((row) => row['name'].toString()).toList();
  }

  Future<List<EmployeeModel>> getAllPersons() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('person');
    return List.generate(maps.length, (i) => EmployeeModel.fromMap(maps[i]));
  }

  Future<void> deleteAllPersons() async {
    final db = await database;
    await db.delete('person');
  }

  Future<void> deletePerson(String name) async {
    final db = await database;
    await db.delete('person', where: 'name = ?', whereArgs: [name]);
  }

  Future<bool> personExists(String name) async {
    final db = await database;
    final result = await db.query(
      'person',
      where: 'name = ?',
      whereArgs: [name],
    );
    return result.isNotEmpty;
  }

  Future<void> updateEmployeeIdByName(String name, String? employeeId) async {
    final db = await database;
    await db.update(
      'person',
      {'employeeId': employeeId},
      where: 'name = ?',
      whereArgs: [name],
    );
  }

  Future<void> updateAttendanceEmployeeId({
    required String oldId,
    required String newEmployeeId,
  }) async {
    final db = await database;
    await db.update(
      'attendance',
      {'employeeId': newEmployeeId},
      where: 'employeeId = ?',
      whereArgs: [oldId],
    );
  }

  Future<void> markPersonAsSynced(String name) async {
    final db = await database;
    await db.update(
      'person',
      {'synced': 1},
      where: 'name = ?',
      whereArgs: [name],
    );
  }

  Future<void> insertOrUpdateAttendance({
    required String employeeId,
    required String name,
    required String timestamp,
    required String date,
    required bool isClockIn,
    int synced = 0,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await db.query(
      'attendance',
      where: 'employeeId = ? AND date = ?',
      whereArgs: [employeeId, date],
    );

    if (existing.isNotEmpty) {
      final record = existing.first;
      int resolvedSynced = synced;
      // If server cache passes synced=1 for clockIn, but local record has unsynced clockOut, preserve synced=0
      if (synced == 1 && record['synced'] == 0 && isClockIn && record['clockOut'] != null) {
        resolvedSynced = 0;
      }

      await db.update(
        'attendance',
        {
          isClockIn ? 'clockIn' : 'clockOut': timestamp,
          'name': name,
          'updated_at': now,
          'status':
              (record['clockIn'] != null || isClockIn) &&
                      (record['clockOut'] != null || !isClockIn)
                  ? 'complete'
                  : 'pending',
          'synced': resolvedSynced,
        },
        where: 'id = ?',
        whereArgs: [record['id']],
      );
    } else {
      await db.insert('attendance', {
        'employeeId': employeeId,
        'name': name,
        isClockIn ? 'clockIn' : 'clockOut': timestamp,
        'date': date,
        'created_at': now,
        'updated_at': now,
        'status': 'pending',
        'synced': synced,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<List<Map<String, Object?>>> getUnsyncedAttendance() async {
    final db = await database;
    final records = await db.query(
      'attendance',
      where: 'synced = ?',
      whereArgs: [0],
    );

    Map<String, Map<String, Object?>> mergedRecords = {};
    for (var record in records) {
      String key = '${record['employeeId']}_${record['date']}';
      if (mergedRecords.containsKey(key)) {
        var existing = mergedRecords[key]!;
        if (record['clockIn'] != null) {
          existing['clockIn'] = record['clockIn'];
        }
        if (record['clockOut'] != null) {
          existing['clockOut'] = record['clockOut'];
        }
        existing['status'] =
            (existing['clockIn'] != null && existing['clockOut'] != null)
                ? 'complete'
                : 'pending';
      } else {
        mergedRecords[key] = Map<String, Object?>.from(record);
      }
    }
    return mergedRecords.values.toList();
  }

  Future<void> markAttendanceAsSynced(int id) async {
    final db = await database;
    final record = await db.query('attendance', where: 'id = ?', whereArgs: [id]);
    if (record.isNotEmpty) {
      final empId = record.first['employeeId'];
      final date = record.first['date'];
      await db.update(
        'attendance',
        {
          'synced': 1,
          'status': 'complete',
          'last_sync_attempt': DateTime.now().toUtc().toIso8601String(),
          'sync_error': null,
        },
        where: 'employeeId = ? AND date = ?',
        whereArgs: [empId, date],
      );
    } else {
      await db.update(
        'attendance',
        {
          'synced': 1,
          'status': 'complete',
          'last_sync_attempt': DateTime.now().toUtc().toIso8601String(),
          'sync_error': null,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  /// Get attendance record for today (checks both local and UTC date strings)
  Future<Map<String, dynamic>?> getTodayAttendance(String employeeId) async {
    final db = await database;
    final todayLocal = DateTime.now().toIso8601String().substring(0, 10);
    final todayUtc = DateTime.now().toUtc().toIso8601String().substring(0, 10);

    final results = await db.query(
      'attendance',
      where: 'employeeId = ? AND (date = ? OR date = ?)',
      whereArgs: [employeeId, todayLocal, todayUtc],
      orderBy: 'id DESC',
      limit: 1,
    );

    if (results.isNotEmpty) {
      return results.first;
    }
    return null;
  }

  Future<bool> hasClockedInToday(String employeeId) async {
    final record = await getTodayAttendance(employeeId);
    return record != null && record['clockIn'] != null;
  }

  Future<bool> hasClockedOutToday(String employeeId) async {
    final record = await getTodayAttendance(employeeId);
    return record != null && record['clockOut'] != null;
  }

  Future<void> updateSyncError(int id, String error) async {
    final db = await database;
    await db.update(
      'attendance',
      {
        'sync_error': error,
        'last_sync_attempt': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteAttendance(int id) async {
    final db = await database;
    await db.delete('attendance', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> insertLocationLog({
    required String userId,
    String? attendanceId,
    required double latitude,
    required double longitude,
    double? accuracy,
    double? speed,
    double? heading,
    double? altitude,
    required String capturedAt,
  }) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.insert('location_logs', {
      'user_id': userId,
      'attendance_id': attendanceId,
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      'speed': speed,
      'heading': heading,
      'altitude': altitude,
      'captured_at': capturedAt,
      'created_at': now,
      'synced': 0,
      'sync_status': 0,
      'sync_attempts': 0,
      'last_error': null,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, dynamic>>> lockPendingLocationLogs({
    int limit = 50,
  }) async {
    final db = await database;
    List<int> lockedIds = <int>[];

    await db.transaction((txn) async {
      final pendingRows = await txn.query(
        'location_logs',
        columns: ['id'],
        where: 'sync_status = ?',
        whereArgs: [0],
        orderBy: 'id ASC',
        limit: limit,
      );

      lockedIds =
          pendingRows
              .map((row) => (row['id'] as num).toInt())
              .toList(growable: false);

      if (lockedIds.isEmpty) {
        return;
      }

      final placeholders = _buildInClausePlaceholders(lockedIds.length);
      await txn.rawUpdate(
        'UPDATE location_logs SET sync_status = 2 WHERE id IN ($placeholders)',
        lockedIds,
      );
    });

    if (lockedIds.isEmpty) {
      return <Map<String, dynamic>>[];
    }

    final placeholders = _buildInClausePlaceholders(lockedIds.length);
    return db.query(
      'location_logs',
      where: 'id IN ($placeholders)',
      whereArgs: lockedIds,
      orderBy: 'id ASC',
    );
  }

  Future<void> deleteLocationLog(int id) async {
    final db = await database;
    await db.delete('location_logs', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markLocationLogSynced(int id) async {
    await markLocationLogsSynced(<int>[id]);
  }

  Future<void> markLocationLogsSynced(List<int> ids) async {
    if (ids.isEmpty) {
      return;
    }

    final db = await database;
    final placeholders = _buildInClausePlaceholders(ids.length);
    await db.rawUpdate(
      'UPDATE location_logs SET sync_status = 1, synced = 1, last_error = NULL WHERE id IN ($placeholders)',
      ids,
    );
  }

  Future<void> updateLocationLogSyncFailure(int id, String error) async {
    await releaseLocationLogsForRetry(<int>[id], error);
  }

  Future<void> releaseLocationLogsForRetry(List<int> ids, String error) async {
    if (ids.isEmpty) {
      return;
    }

    final db = await database;
    final placeholders = _buildInClausePlaceholders(ids.length);
    await db.rawUpdate(
      'UPDATE location_logs SET sync_status = 0, synced = 0, sync_attempts = sync_attempts + 1, last_error = ? WHERE id IN ($placeholders)',
      [error, ...ids],
    );
  }

  String _buildInClausePlaceholders(int count) {
    return List<String>.filled(count, '?').join(', ');
  }

  Future<void> cleanUpDuplicateAttendance() async {
    final db = await database;
    final records = await db.query('attendance', orderBy: 'id ASC');
    Map<String, Map<String, Object?>> uniqueRecords = {};

    for (var record in records) {
      String key = '${record['employeeId']}_${record['date']}';
      if (uniqueRecords.containsKey(key)) {
        var existing = uniqueRecords[key]!;
        if (record['clockIn'] != null && existing['clockIn'] == null) {
          existing['clockIn'] = record['clockIn'];
        }
        if (record['clockOut'] != null && existing['clockOut'] == null) {
          existing['clockOut'] = record['clockOut'];
        }
        if (record['synced'] == 0 || existing['synced'] == 0) {
          existing['synced'] = 0;
        }
        existing['status'] =
            (existing['clockIn'] != null && existing['clockOut'] != null)
                ? 'complete'
                : 'pending';
        // Delete duplicate
        await db.delete(
          'attendance',
          where: 'id = ?',
          whereArgs: [record['id']],
        );
      } else {
        uniqueRecords[key] = Map<String, Object?>.from(record);
      }
    }

    // Update merged records
    for (var record in uniqueRecords.values) {
      await db.update(
        'attendance',
        {
          'clockIn': record['clockIn'],
          'clockOut': record['clockOut'],
          'status': record['status'],
          'synced': record['synced'],
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [record['id']],
      );
    }
  }
}
