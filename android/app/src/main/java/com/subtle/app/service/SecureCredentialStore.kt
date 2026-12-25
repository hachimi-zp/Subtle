package com.subtle.app.service

import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android Keystore (AES-256-GCM) credential store for API keys.
 * Transparently migrates legacy plaintext SharedPreferences keys and removes them.
 */
object SecureCredentialStore {
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val KEY_ALIAS = "subtle_llm_api_key_aes_v1"
    private const val PREF_KEY_ENC = "llmApiKeyEnc"
    private const val PREF_KEY_LEGACY = "llmApiKey"
    private const val PREFIX = "ks1:"

    fun loadApiKey(prefs: SharedPreferences): String {
        val enc = prefs.getString(PREF_KEY_ENC, "").orEmpty()
        if (enc.isNotEmpty()) {
            val decrypted = decrypt(enc)
            if (decrypted.isNotEmpty()) {
                if (prefs.contains(PREF_KEY_LEGACY)) {
                    prefs.edit().remove(PREF_KEY_LEGACY).apply()
                }
                return decrypted
            }
        }

        // One-time transparent migration from legacy plaintext SharedPreferences entry
        val legacy = prefs.getString(PREF_KEY_LEGACY, "").orEmpty().trim()
        if (legacy.isNotEmpty()) {
            saveApiKey(prefs, legacy)
            return legacy
        }
        return ""
    }

    fun saveApiKey(prefs: SharedPreferences, plainApiKey: String) {
        val clean = plainApiKey.trim()
        if (clean.isEmpty()) {
            prefs.edit()
                .remove(PREF_KEY_ENC)
                .remove(PREF_KEY_LEGACY)
                .apply()
            return
        }
        val enc = encrypt(clean)
        if (enc.isNotEmpty()) {
            prefs.edit()
                .putString(PREF_KEY_ENC, enc)
                .remove(PREF_KEY_LEGACY)
                .apply()
        }
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGen.init(spec)
        return keyGen.generateKey()
    }

    private fun encrypt(plainText: String): String {
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val iv = cipher.iv
            val cipherBytes = cipher.doFinal(plainText.toByteArray(Charsets.UTF_8))
            val ivB64 = Base64.encodeToString(iv, Base64.NO_WRAP)
            val ctB64 = Base64.encodeToString(cipherBytes, Base64.NO_WRAP)
            "$PREFIX$ivB64:$ctB64"
        } catch (_: Exception) {
            ""
        }
    }

    private fun decrypt(stored: String): String {
        if (!stored.startsWith(PREFIX)) return ""
        return try {
            val body = stored.removePrefix(PREFIX)
            val sep = body.indexOf(':')
            if (sep <= 0 || sep >= body.length - 1) return ""
            val iv = Base64.decode(body.substring(0, sep), Base64.NO_WRAP)
            val ct = Base64.decode(body.substring(sep + 1), Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ct), Charsets.UTF_8)
        } catch (_: Exception) {
            ""
        }
    }
}
