package app.hally.hally

import android.content.Context
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * `hally/text_reader`: reads the text of a photo on the phone (ML Kit through Google Play services), for the vaccine
 * card and test results. The photo never leaves the phone; Dart gets the lines with their boxes and parses them.
 */
object TextReader {
    fun read(context: Context, path: String, result: MethodChannel.Result) {
        val image = try {
            InputImage.fromFilePath(context, Uri.fromFile(File(path)))
        } catch (e: Exception) {
            result.error("unreadable", e.message, null)
            return
        }
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        recognizer.process(image)
            .addOnSuccessListener { text ->
                val lines = text.textBlocks.flatMap { it.lines }.mapNotNull { line ->
                    val box = line.boundingBox ?: return@mapNotNull null
                    mapOf("text" to line.text, "left" to box.left, "top" to box.top, "right" to box.right, "bottom" to box.bottom)
                }
                result.success(lines)
                recognizer.close()
            }
            .addOnFailureListener { e ->
                // The first use can run before Play services has downloaded the model.
                result.error("unavailable", e.message, null)
                recognizer.close()
            }
    }
}
