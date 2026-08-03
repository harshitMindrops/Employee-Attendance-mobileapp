package com.example.attendance_app

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * Native SQLite helper for location logs. Schema matches Flutter DbService location_logs table
 * so data can be synced from native when app is in background or killed.
 */
class LocationDbHelper(context: Context) : SQLiteOpenHelper(
    context,
    DATABASE_NAME,
    null,
    DATABASE_VERSION
) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""
            CREATE TABLE $TABLE_LOCATION_LOGS (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id TEXT NOT NULL,
                attendance_id TEXT,
                latitude REAL NOT NULL,
                longitude REAL NOT NULL,
                accuracy REAL,
                speed REAL,
                heading REAL,
                altitude REAL,
                scheduled_for TEXT NOT NULL,
                captured_at TEXT NOT NULL,
                synced INTEGER DEFAULT 0,
                sync_status INTEGER DEFAULT 0,
                sync_attempts INTEGER DEFAULT 0,
                last_error TEXT,
                created_at TEXT NOT NULL
            )
        """.trimIndent())
        db.execSQL(
            "CREATE INDEX idx_${TABLE_LOCATION_LOGS}_scheduled_for ON $TABLE_LOCATION_LOGS(scheduled_for)"
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 1) {
            onCreate(db)
        }
        if (oldVersion < 2) {
            db.execSQL(
                "ALTER TABLE $TABLE_LOCATION_LOGS ADD COLUMN sync_status INTEGER DEFAULT 0"
            )
            db.execSQL(
                "UPDATE $TABLE_LOCATION_LOGS SET sync_status = CASE WHEN synced = 1 THEN 1 ELSE 0 END"
            )
        }
        if (oldVersion < 3) {
            db.execSQL(
                "ALTER TABLE $TABLE_LOCATION_LOGS ADD COLUMN scheduled_for TEXT"
            )
            db.execSQL(
                "UPDATE $TABLE_LOCATION_LOGS SET scheduled_for = captured_at WHERE scheduled_for IS NULL"
            )
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS idx_${TABLE_LOCATION_LOGS}_scheduled_for ON $TABLE_LOCATION_LOGS(scheduled_for)"
            )
        }
    }

    companion object {
        private const val DATABASE_NAME = "native_location.db"
        private const val DATABASE_VERSION = 3
        const val TABLE_LOCATION_LOGS = "location_logs"
    }
}
