package com.docviewer.docviewer

import android.util.Base64
import android.util.Xml
import org.apache.poi.poifs.crypt.Decryptor
import org.apache.poi.poifs.crypt.EncryptionInfo
import org.apache.poi.poifs.filesystem.POIFSFileSystem
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

class PasswordException(val wrong: Boolean) : Exception("Password needed")

// Unlocks password-protected DOCX, XLSX, XLSM and PPTX files.
object OfficeCrypto {

    // A normal file of these types is a ZIP. A locked one is not.
    fun isLocked(file: File): Boolean = file.inputStream().use {
        it.read() == 0xD0 && it.read() == 0xCF
    }

    fun decrypt(source: File, password: String, target: File) {
        POIFSFileSystem(source, true).use { fs ->
            val info = fs.createDocumentInputStream("EncryptionInfo").use { it.readBytes() }
            val isAgile = info[0].toInt() == 4 && info[2].toInt() == 4

            if (isAgile) {
                agile(fs, info, password, target)
            } else {
                // Office 2007 files: the library handles these.
                val decryptor = Decryptor.getInstance(EncryptionInfo(fs))
                if (!decryptor.verifyPassword(password)) throw PasswordException(true)
                decryptor.getDataStream(fs).use { input ->
                    target.outputStream().use { input.copyTo(it) }
                }
            }
        }
    }

    // Office 2010 and newer, following Microsoft's MS-OFFCRYPTO specification.
    private fun agile(fs: POIFSFileSystem, info: ByteArray, password: String, target: File) {
        val data = mutableMapOf<String, String>()
        val key = mutableMapOf<String, String>()

        val parser = Xml.newPullParser()
        parser.setInput(info.inputStream(8, info.size - 8), "UTF-8")
        while (parser.next() != XmlPullParser.END_DOCUMENT) {
            if (parser.eventType != XmlPullParser.START_TAG) continue
            val map = when (parser.name) {
                "keyData" -> data
                "encryptedKey" -> key
                else -> continue
            }
            for (i in 0 until parser.attributeCount) {
                map[parser.getAttributeName(i)] = parser.getAttributeValue(i)
            }
        }

        fun bytes(value: String) = Base64.decode(value, Base64.DEFAULT)

        fun hash(algorithm: String, first: ByteArray, second: ByteArray): ByteArray =
            MessageDigest.getInstance(algorithm.replace("SHA", "SHA-")).run {
                update(first)
                update(second)
                digest()
            }

        fun number(value: Int) =
            ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(value).array()

        fun aes(secret: ByteArray, iv: ByteArray, input: ByteArray): ByteArray {
            val cipher = Cipher.getInstance("AES/CBC/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(secret, "AES"),
                IvParameterSpec(iv.copyOf(16))
            )
            return cipher.doFinal(input)
        }

        val algorithm = key.getValue("hashAlgorithm")
        val salt = bytes(key.getValue("saltValue"))
        var base = hash(algorithm, salt, password.toByteArray(Charsets.UTF_16LE))
        for (i in 0 until key.getValue("spinCount").toInt()) {
            base = hash(algorithm, number(i), base)
        }

        fun unlock(block: String, field: String): ByteArray {
            val blockKey = block.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            val derived = hash(algorithm, base, blockKey)
            val size = key.getValue("keyBits").toInt() / 8
            val secret = ByteArray(size) { if (it < derived.size) derived[it] else 0x36 }
            return aes(secret, salt, bytes(key.getValue(field)))
        }

        val input = unlock("fea7d2763b4b9e79", "encryptedVerifierHashInput")
        val expected = unlock("d7aa0f6d3061344e", "encryptedVerifierHashValue")
        val actual = hash(algorithm, input, ByteArray(0))
        if (!actual.contentEquals(expected.copyOf(actual.size))) {
            throw PasswordException(true)
        }

        val secret = unlock("146e0be7abacd0d6", "encryptedKeyValue")
            .copyOf(data.getValue("keyBits").toInt() / 8)
        val dataSalt = bytes(data.getValue("saltValue"))
        val dataAlgorithm = data.getValue("hashAlgorithm")

        // The file is encrypted in blocks of 4096 bytes.
        fs.createDocumentInputStream("EncryptedPackage").use { stream ->
            val all = stream.readBytes()
            var left = ByteBuffer.wrap(all, 0, 8).order(ByteOrder.LITTLE_ENDIAN).long
            var offset = 8
            var block = 0

            target.outputStream().use { out ->
                while (left > 0 && offset < all.size) {
                    val end = minOf(offset + 4096, all.size)
                    val plain = aes(
                        secret,
                        hash(dataAlgorithm, dataSalt, number(block)),
                        all.copyOfRange(offset, end)
                    )
                    val count = minOf(left, plain.size.toLong()).toInt()
                    out.write(plain, 0, count)
                    left -= count
                    offset = end
                    block++
                }
            }
        }
    }
}
