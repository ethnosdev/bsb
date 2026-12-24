package dev.ethnos.bsb

import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val CONTENT_URI_CHANNEL = "dev.ethnos.bsb/content_uri"
        private const val DATABASE_STORAGE_CHANNEL = "dev.ethnos.bsb/database_storage"
        private const val DEFAULT_MAX_BYTES = 2 * 1024 * 1024 // 2 MiB
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CONTENT_URI_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method != "readContentUri") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val uriString = call.argument<String>("uri")
            val maxBytes = call.argument<Int>("maxBytes") ?: DEFAULT_MAX_BYTES
            if (uriString.isNullOrBlank() || maxBytes <= 0) {
                result.error("INVALID_ARGS", "Invalid uri or maxBytes", null)
                return@setMethodCallHandler
            }

            ioExecutor.execute {
                try {
                    val uri = Uri.parse(uriString)
                    val bytes = readUriWithCap(uri, maxBytes)
                    mainHandler.post { result.success(bytes) }
                } catch (e: FileTooLargeException) {
                    mainHandler.post {
                        result.error("FILE_TOO_LARGE", e.message, null)
                    }
                } catch (e: SecurityException) {
                    mainHandler.post {
                        result.error(
                            "SECURITY_ERROR",
                            "Permission denied reading playlist file.",
                            null,
                        )
                    }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error(
                            "IO_ERROR",
                            e.message ?: "Unable to read playlist file.",
                            null,
                        )
                    }
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DATABASE_STORAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method != "getDatabasesPath") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val dbDir = applicationContext.getDatabasePath("user_annotations.db").parentFile
            if (dbDir == null) {
                result.error(
                    "STORAGE_ERROR",
                    "Unable to resolve Android databases directory.",
                    null,
                )
                return@setMethodCallHandler
            }
            if (!dbDir.exists() && !dbDir.mkdirs() && !dbDir.exists()) {
                result.error(
                    "STORAGE_ERROR",
                    "Unable to create Android databases directory: ${dbDir.absolutePath}",
                    null,
                )
                return@setMethodCallHandler
            }
            result.success(dbDir.absolutePath)
        }
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private fun readUriWithCap(uri: Uri, maxBytes: Int): ByteArray? {
        val stream = contentResolver.openInputStream(uri) ?: return null
        stream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                total += read
                if (total > maxBytes) {
                    throw FileTooLargeException(
                        "Playlist file exceeds the ${maxBytes / (1024 * 1024)} MB limit.",
                    )
                }
                output.write(buffer, 0, read)
            }
            return output.toByteArray()
        }
    }

    private class FileTooLargeException(message: String) : IOException(message)
}
