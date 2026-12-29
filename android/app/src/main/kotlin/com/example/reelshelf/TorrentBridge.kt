package com.example.reelshelf

// The torrent engine for the Android app.
//
// It wraps libtorrent4j (a Java interface to the libtorrent C++ library, from Maven Central) and
// exposes it to Dart through one MethodChannel called "reelshelf/torrent".
// Dart side: lib/services/native_torrent_engine.dart.
//
// The session lives in a Kotlin singleton, so it keeps downloading while the process is alive
// (the foreground notification keeps the process alive), even if the screen is closed.

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.libtorrent4j.SessionHandle
import org.libtorrent4j.Sha1Hash
import org.libtorrent4j.SessionManager
import org.libtorrent4j.AlertListener
import org.libtorrent4j.alerts.AddTorrentAlert
import org.libtorrent4j.alerts.Alert
import org.libtorrent4j.alerts.AlertType
import org.libtorrent4j.TorrentFlags
import org.libtorrent4j.TorrentHandle
import org.libtorrent4j.TorrentStatus
import org.libtorrent4j.swig.torrent_flags_t
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

object TorrentBridge {
    private const val CHANNEL = "reelshelf/torrent"

    // All libtorrent calls run on this one background thread, so the UI never waits on the network library.
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var session: SessionManager? = null

    // The id the app uses for each torrent, and the info hash (lowercase hex) behind it.
    private val idByHash = HashMap<String, Int>()
    private val hashById = HashMap<Int, String>()
    private var nextId = 1

    // The info hash (kept as libtorrent's own hash object) of each torrent libtorrent has finished adding.
    // libtorrent adds torrents in the background and tells us through an "add torrent" alert, which fills this
    // on libtorrent's alert thread.
    //
    // IMPORTANT: we keep the HASH, never the handle that comes inside the alert. That handle points into the
    // alert's own memory, which libtorrent frees as soon as the alert has been handled. Calling status() on it
    // later read freed memory and crashed the app natively (SIGSEGV, "snapshot:status()" in the crash log).
    // Instead a fresh, safe handle is looked up from the hash each time it is needed (see handleFor).
    private val known = ConcurrentHashMap<String, Sha1Hash>()

    // ---- crash breadcrumbs ----------------------------------------------------------------------
    // A native crash (SIGSEGV) kills the app instantly and cannot be caught, so before every risky call we
    // write its name to a tiny file, and write "idle" when it returns. If the app dies mid-call, the file
    // still names the call, and the next launch reports it (see crashNote). One file per thread.
    private var crumbDir: File? = null

    // Set at start-up when the previous run died inside a call, for example "addMagnet:download".
    @Volatile private var crashNote: String? = null

    private fun crumb(stage: String) {
        val dir = crumbDir ?: return
        try {
            val name = Thread.currentThread().name.replace(Regex("[^A-Za-z0-9_-]"), "_")
            File(dir, "crumb-$name.txt").writeText(stage)
        } catch (_: Throwable) {
            // Diagnostics must never break the engine.
        }
    }

    // Reads the files left by the last run, remembers any that did not finish, then clears them.
    private fun loadCrashNote(dir: File) {
        val notes = ArrayList<String>()
        try {
            dir.listFiles { f -> f.name.startsWith("crumb-") }?.forEach { f ->
                val text = f.readText().trim()
                if (text.isNotEmpty() && text != "idle") notes.add(text)
                f.delete()
            }
        } catch (_: Throwable) {
        }
        crashNote = if (notes.isEmpty()) null else notes.joinToString(" | ")
    }

    /** Connects the channel. Called from MainActivity when the Flutter engine is ready. */
    fun register(messenger: BinaryMessenger, filesDir: File) {
        if (crumbDir == null) {
            crumbDir = File(filesDir, "torrent-crumbs").apply { mkdirs() }
            loadCrashNote(crumbDir!!)
        }
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    // Runs [block] on the worker thread and sends its value (or its error) back to Dart on the main thread.
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            try {
                val value = dispatch(call)
                mainHandler.post { result.success(value) }
            } catch (e: Throwable) {
                val message = e.message ?: e.toString()
                mainHandler.post { result.error("torrent", message, null) }
            }
        }
    }

    private fun dispatch(call: MethodCall): Any? {
        return when (call.method) {
            "start" -> start()
            "addMagnet" -> addMagnet(call.argument<String>("magnet")!!, call.argument<String>("path")!!)
            "pause" -> pause(call.argument<Int>("id")!!)
            "resume" -> resume(call.argument<Int>("id")!!)
            "remove" -> remove(call.argument<Int>("id")!!, call.argument<Boolean>("deleteFiles") ?: false)
            "setDownloadLimit" -> setDownloadLimit(call.argument<Int>("bytes") ?: 0)
            "setUploadLimit" -> setUploadLimit(call.argument<Int>("bytes") ?: 0)
            "snapshot" -> snapshot()
            "crashNote" -> crashNote
            else -> throw IllegalArgumentException("Unknown torrent call: ${call.method}")
        }
    }

    // ---- session --------------------------------------------------------------------------------

    // Starts libtorrent once. Calling it again (for example after the screen was closed and reopened) does nothing.
    private fun start(): Boolean {
        if (session?.isRunning == true) return true
        crumb("start:SessionManager()")
        val s = SessionManager()
        s.addListener(object : AlertListener {
            // null means "tell me about every alert"; we only act on the one below.
            override fun types(): IntArray? = null

            override fun alert(alert: Alert<*>) {
                // Runs on libtorrent's own thread: nothing may escape from here, or the app would crash.
                try {
                    if (alert.type() == AlertType.ADD_TORRENT) {
                        crumb("alert:add_torrent handle()")
                        val th = (alert as AddTorrentAlert).handle()
                        if (th != null && th.isValid) {
                            // infoHash() returns a copy that libtorrent hands over to us, so it stays valid.
                            crumb("alert:infoHash")
                            val sha = th.infoHash()
                            known[sha.toHex().lowercase()] = sha
                        }
                        crumb("idle")
                    }
                } catch (_: Throwable) {
                }
            }
        })
        crumb("start:s.start()")
        s.start()
        session = s
        crumb("idle")
        return true
    }

    private fun sm(): SessionManager =
        session ?: throw IllegalStateException("The torrent engine has not been started.")

    // Finds the live torrent for an id, or null while libtorrent is still adding it.
    // Always asks the session for a fresh handle, so it never points at freed memory.
    private fun handleFor(id: Int): TorrentHandle? {
        val hash = hashById[id] ?: return null
        val sha = known[hash] ?: return null
        crumb("find torrent")
        val th = sm().find(sha)
        crumb("idle")
        return if (th != null && th.isValid) th else null
    }

    // ---- adding and controlling torrents ---------------------------------------------------------

    private fun addMagnet(magnet: String, savePath: String): Int {
        val hash = infoHashOf(magnet)
            ?: throw IllegalArgumentException("That does not look like a valid magnet link.")

        // Already known (the app was reopened while the download kept running): reuse it, do not add twice.
        idByHash[hash]?.let { existing ->
            if (handleFor(existing) != null) return existing
        }

        val dir = File(savePath)
        if (!dir.exists()) dir.mkdirs()

        // libtorrent adds the torrent in the background; it checks files already on disk and carries on.
        crumb("addMagnet:download")
        sm().download(magnet, dir, torrent_flags_t())
        crumb("idle")

        val id = idByHash.getOrPut(hash) { nextId++ }
        hashById[id] = hash
        return id
    }

    private fun pause(id: Int): Boolean {
        val th = handleFor(id) ?: return false
        // Take the torrent out of libtorrent's own queue so it stays paused until the app resumes it.
        th.unsetFlags(TorrentFlags.AUTO_MANAGED)
        th.pause()
        return true
    }

    private fun resume(id: Int): Boolean {
        val th = handleFor(id) ?: return false
        th.unsetFlags(TorrentFlags.AUTO_MANAGED) // the app does its own queueing
        th.resume()
        return true
    }

    private fun remove(id: Int, deleteFiles: Boolean): Boolean {
        val th = handleFor(id)
        if (th != null) {
            if (deleteFiles) sm().remove(th, SessionHandle.DELETE_FILES) else sm().remove(th)
        }
        hashById.remove(id)?.let {
            idByHash.remove(it)
            known.remove(it)
        }
        return true
    }

    // Speed limits in bytes per second. 0 means unlimited.
    private fun setDownloadLimit(bytes: Int): Boolean {
        crumb("limit:downloadRateLimit")
        sm().downloadRateLimit(if (bytes < 0) 0 else bytes)
        crumb("idle")
        return true
    }

    private fun setUploadLimit(bytes: Int): Boolean {
        crumb("limit:uploadRateLimit")
        sm().uploadRateLimit(if (bytes < 0) 0 else bytes)
        crumb("idle")
        return true
    }

    // ---- progress ---------------------------------------------------------------------------------

    // One map per torrent that libtorrent has finished adding. Dart asks for this about once a second.
    private fun snapshot(): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        val s = session ?: return out
        if (!s.isRunning) return out
        for ((id, hash) in hashById.entries.toList()) {
            val sha = known[hash] ?: continue
            crumb("snapshot:find id=$id")
            val th = s.find(sha)
            if (th == null || !th.isValid) continue
            crumb("snapshot:status() id=$id")
            val st = th.status(true)
            crumb("snapshot:read fields id=$id")
            out.add(
                mapOf(
                    "id" to id,
                    "state" to stateLabel(st.state()),
                    "progress" to st.progress().toDouble(),
                    "downRate" to st.downloadPayloadRate(),
                    "upRate" to st.uploadPayloadRate(),
                    "peers" to st.numPeers(),
                    "hasMetadata" to st.hasMetadata(),
                    "totalDone" to st.totalWantedDone(),
                    "totalWanted" to st.totalWanted(),
                    // Name of the torrent's content (file or folder under the save path).
                    // Used by Dart to keep half-downloaded files out of the library.
                    "name" to (st.name() ?: ""),
                )
            )
        }
        crumb("idle")
        return out
    }

    private fun stateLabel(state: TorrentStatus.State): String = when (state) {
        TorrentStatus.State.CHECKING_FILES -> "Checking files"
        TorrentStatus.State.DOWNLOADING_METADATA -> "Fetching info"
        TorrentStatus.State.DOWNLOADING -> "Downloading"
        TorrentStatus.State.FINISHED -> "Finished"
        TorrentStatus.State.SEEDING -> "Seeding"
        TorrentStatus.State.CHECKING_RESUME_DATA -> "Checking files"
        else -> "Working"
    }

    // ---- magnet parsing -----------------------------------------------------------------------------

    // Pulls the info hash out of "magnet:?xt=urn:btih:<hash>..." and returns it as 40 lowercase hex characters.
    // The hash is written either as 40 hex characters or as 32 base32 characters. Returns null if neither.
    private fun infoHashOf(magnet: String): String? {
        val m = Regex("xt=urn:btih:([A-Za-z0-9]+)", RegexOption.IGNORE_CASE).find(magnet) ?: return null
        val raw = m.groupValues[1]
        if (raw.length == 40 && raw.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }) return raw.lowercase()
        if (raw.length == 32) return base32ToHex(raw.uppercase())
        return null
    }

    // Converts a 32-character base32 string (RFC 4648 alphabet) to 40 hex characters.
    private fun base32ToHex(input: String): String? {
        val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        var bits = 0L
        var bitCount = 0
        val sb = StringBuilder()
        for (c in input) {
            val v = alphabet.indexOf(c)
            if (v < 0) return null
            bits = (bits shl 5) or v.toLong()
            bitCount += 5
            while (bitCount >= 8) {
                val byte = ((bits shr (bitCount - 8)) and 0xFF).toInt()
                sb.append("%02x".format(byte))
                bitCount -= 8
                bits = bits and ((1L shl bitCount) - 1)
            }
        }
        return if (sb.length == 40) sb.toString() else null
    }
}
