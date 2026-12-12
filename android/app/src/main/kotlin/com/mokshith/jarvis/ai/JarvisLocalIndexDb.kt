package com.mokshith.jarvis.ai

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File
import java.security.MessageDigest

/** Private on-device SQLite/FTS4 memory index. */
class JarvisLocalIndexDb private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, "jarvis_local_index.db", null, 2) {
    companion object {
        @Volatile private var instance: JarvisLocalIndexDb? = null
        fun getInstance(context: Context): JarvisLocalIndexDb =
            instance ?: synchronized(this) { instance ?: JarvisLocalIndexDb(context).also { instance = it } }
        private const val DEDUP_WINDOW_MS = 30L * 60L * 1000L
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE memory_entries (
            _id INTEGER PRIMARY KEY AUTOINCREMENT,
            source TEXT NOT NULL,
            package_name TEXT NOT NULL,
            content TEXT NOT NULL,
            content_hash TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            title TEXT NOT NULL DEFAULT '',
            tags TEXT NOT NULL DEFAULT '',
            importance INTEGER NOT NULL DEFAULT 0,
            source_uri TEXT NOT NULL DEFAULT '',
            chunk_index INTEGER NOT NULL DEFAULT 0
        )""")
        db.execSQL("CREATE INDEX memory_hash_time ON memory_entries(content_hash, created_at)")
        db.execSQL("CREATE INDEX memory_source_time ON memory_entries(source, created_at)")
        db.execSQL("CREATE VIRTUAL TABLE memory_fts USING fts4(content, package_name, source, tokenize=unicode61)")
    }

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL("ALTER TABLE memory_entries ADD COLUMN title TEXT NOT NULL DEFAULT ''")
            db.execSQL("ALTER TABLE memory_entries ADD COLUMN tags TEXT NOT NULL DEFAULT ''")
            db.execSQL("ALTER TABLE memory_entries ADD COLUMN importance INTEGER NOT NULL DEFAULT 0")
            db.execSQL("ALTER TABLE memory_entries ADD COLUMN source_uri TEXT NOT NULL DEFAULT ''")
            db.execSQL("ALTER TABLE memory_entries ADD COLUMN chunk_index INTEGER NOT NULL DEFAULT 0")
            db.execSQL("CREATE INDEX IF NOT EXISTS memory_source_time ON memory_entries(source, created_at)")
        }
    }

    @Synchronized
    fun indexDocument(
        source: String,
        packageName: String,
        content: String,
        timestamp: Long,
        title: String = "",
        tags: String = "",
        importance: Int = 0,
        sourceUri: String = "",
        chunkIndex: Int = 0
    ): Long {
        val clean = content.trim().take(20000)
        if (clean.length < 3) return -1L
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(clean.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val db = writableDatabase
        db.beginTransaction()
        try {
            val cursor = db.rawQuery(
                "SELECT _id FROM memory_entries WHERE content_hash=? AND created_at>=? LIMIT 1",
                arrayOf(digest, (timestamp - DEDUP_WINDOW_MS).toString())
            )
            val duplicate = cursor.use { it.moveToFirst() }
            if (duplicate) {
                db.setTransactionSuccessful()
                return -1L
            }
            val values = ContentValues().apply {
                put("source", source)
                put("package_name", packageName)
                put("content", clean)
                put("content_hash", digest)
                put("created_at", timestamp)
                put("title", title.take(240))
                put("tags", tags.take(1000))
                put("importance", importance.coerceIn(0, 10))
                put("source_uri", sourceUri.take(2048))
                put("chunk_index", chunkIndex.coerceAtLeast(0))
            }
            val id = db.insertOrThrow("memory_entries", null, values)
            val fts = ContentValues().apply {
                put("rowid", id)
                put("content", clean)
                put("package_name", packageName)
                put("source", source)
            }
            db.insertOrThrow("memory_fts", null, fts)
            db.setTransactionSuccessful()
            return id
        } finally {
            db.endTransaction()
        }
    }

    @Synchronized
    fun search(query: String, limit: Int = 8, sourceFilter: String? = null): List<Map<String, Any>> {
        val terms = query.lowercase().split(Regex("[^\\p{L}\\p{N}]+"))
            .map { token -> token.filter { ch -> ch.isLetterOrDigit() } }
            .filter { it.length > 1 }.distinct().take(10)
        if (terms.isEmpty()) return emptyList()
        val safeLimit = limit.coerceIn(1, 50)
        val match = terms.joinToString(" OR ") { "$it*" }
        val sql = """SELECT e._id, e.source, e.package_name, e.content, e.created_at,
            e.title, e.tags, e.importance, e.source_uri, e.chunk_index
            FROM memory_fts f JOIN memory_entries e ON e._id=f.rowid
            WHERE memory_fts MATCH ? AND (? IS NULL OR e.source=?)
            LIMIT ?"""
        val rows = try {
            readableDatabase.rawQuery(
                sql,
                arrayOf(match, sourceFilter, sourceFilter, (safeLimit * 5).toString())
            ).use { cursorToMaps(it, terms) }
        } catch (ftsError: Exception) {
            android.util.Log.w("JARVIS_INDEX", "FTS search failed; using LIKE fallback", ftsError)
            try {
                val where = terms.joinToString(" OR ") { "e.content LIKE ?" }
                val args = arrayOf(
                    *terms.map { "%$it%" }.toTypedArray(),
                    sourceFilter,
                    sourceFilter,
                    (safeLimit * 5).toString()
                )
                readableDatabase.rawQuery(
                    """SELECT e._id, e.source, e.package_name, e.content, e.created_at,
                        e.title, e.tags, e.importance, e.source_uri, e.chunk_index
                        FROM memory_entries e WHERE ($where)
                        AND (? IS NULL OR e.source=?) LIMIT ?""",
                    args
                ).use { cursorToMaps(it, terms) }
            } catch (fallbackError: Exception) {
                android.util.Log.e("JARVIS_INDEX", "LIKE fallback search failed", fallbackError)
                emptyList()
            }
        }
        return rows.sortedByDescending { it["score"] as Double }.take(safeLimit)
    }

    @Synchronized
    fun listRecent(limit: Int = 30, sourceFilter: String? = null): List<Map<String, Any>> {
        val safeLimit = limit.coerceIn(1, 100)
        return readableDatabase.rawQuery(
            """SELECT _id, source, package_name, content, created_at,
                title, tags, importance, source_uri, chunk_index
                FROM memory_entries WHERE (? IS NULL OR source=?)
                ORDER BY created_at DESC LIMIT ?""",
            arrayOf(sourceFilter, sourceFilter, safeLimit.toString())
        ).use { cursorToMaps(it, emptyList()) }
    }

    private fun cursorToMaps(
        cursor: android.database.Cursor,
        terms: List<String>
    ): List<Map<String, Any>> {
        val output = mutableListOf<Map<String, Any>>()
        val now = System.currentTimeMillis()
        while (cursor.moveToNext()) {
            val content = cursor.getString(3) ?: ""
            val created = cursor.getLong(4)
            val ageHours = (now - created).coerceAtLeast(0L) / 3600000.0
            val recency = 1.0 / (1.0 + ageHours / 168.0)
            val coverage = if (terms.isEmpty()) 0.0 else
                terms.count { content.contains(it, ignoreCase = true) }.toDouble() / terms.size
            val importance = cursor.getInt(7)
            val score = coverage * 3.0 + importance * 0.15 + recency * 0.4
            output.add(mapOf(
                "id" to cursor.getLong(0),
                "source" to cursor.getString(1),
                "packageName" to cursor.getString(2),
                "content" to content,
                "timestamp" to created,
                "title" to cursor.getString(5),
                "tags" to cursor.getString(6),
                "importance" to importance,
                "sourceUri" to cursor.getString(8),
                "chunkIndex" to cursor.getInt(9),
                "recencyScore" to recency,
                "score" to score
            ))
        }
        return output
    }

    @Synchronized
    fun deleteById(id: Long): Boolean {
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("memory_fts", "rowid=?", arrayOf(id.toString()))
            val deleted = db.delete("memory_entries", "_id=?", arrayOf(id.toString())) > 0
            db.setTransactionSuccessful()
            return deleted
        } finally {
            db.endTransaction()
        }
    }

    @Synchronized
    fun stats(): Map<String, Any> {
        readableDatabase.rawQuery(
            "SELECT COUNT(*), COALESCE(MAX(created_at), 0) FROM memory_entries",
            null
        ).use { cursor ->
            if (cursor.moveToFirst()) return mapOf(
                "entries" to cursor.getInt(0),
                "lastIndexedAt" to cursor.getLong(1),
                "databaseBytes" to (readableDatabase.path?.let { File(it).length() } ?: 0L)
            )
        }
        return mapOf("entries" to 0, "lastIndexedAt" to 0L, "databaseBytes" to 0L)
    }

    @Synchronized
    fun clearAll() {
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("memory_fts", null, null)
            db.delete("memory_entries", null, null)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }
}
