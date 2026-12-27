package com.glowpond.core

import com.google.gson.JsonArray
import com.google.gson.JsonElement
import com.google.gson.JsonNull
import com.google.gson.JsonObject
import com.google.gson.JsonParseException
import com.google.gson.JsonParser

/** Small Gson-backed helpers for the snake_case JSON used by GlowPond services. */
internal object ServiceJson {
    fun parseObject(text: String): JsonObject {
        val element = try {
            JsonParser.parseString(text)
        } catch (e: JsonParseException) {
            throw ServiceClientException.Decoding("response is not valid JSON", e)
        }
        if (!element.isJsonObject) throw ServiceClientException.Decoding("expected a JSON object")
        return element.asJsonObject
    }

    fun errorMessage(body: String): String? = try {
        val element = JsonParser.parseString(body)
        if (element.isJsonObject) element.asJsonObject.stringOrNull("error") else null
    } catch (e: RuntimeException) {
        null
    }

    fun check(response: HTTPResponse, vararg accepting: Int) {
        if (response.statusCode !in accepting) {
            throw ServiceClientException.HttpStatus(response.statusCode, errorMessage(response.body))
        }
    }

    fun <T> decode(text: String, mapper: (JsonObject) -> T): T {
        val obj = parseObject(text)
        return try {
            mapper(obj)
        } catch (e: ServiceClientException) {
            throw e
        } catch (e: RuntimeException) {
            throw ServiceClientException.Decoding("could not decode response: ${e.message}", e)
        }
    }
}

internal fun JsonObject.element(name: String): JsonElement? =
    get(name)?.takeUnless { it is JsonNull || it.isJsonNull }

internal fun JsonObject.stringOrNull(name: String): String? = element(name)?.asString

internal fun JsonObject.string(name: String): String =
    stringOrNull(name) ?: throw ServiceClientException.Decoding("missing string field '$name'")

internal fun JsonObject.intOrNull(name: String): Int? = element(name)?.asInt

internal fun JsonObject.int(name: String): Int =
    intOrNull(name) ?: throw ServiceClientException.Decoding("missing integer field '$name'")

internal fun JsonObject.longOrNull(name: String): Long? = element(name)?.asLong

internal fun JsonObject.long(name: String): Long =
    longOrNull(name) ?: throw ServiceClientException.Decoding("missing integer field '$name'")

internal fun JsonObject.doubleOrNull(name: String): Double? = element(name)?.asDouble

internal fun JsonObject.bool(name: String, default: Boolean = false): Boolean =
    element(name)?.asBoolean ?: default

internal fun JsonObject.objOrNull(name: String): JsonObject? = element(name)?.takeIf { it.isJsonObject }?.asJsonObject

internal fun JsonObject.array(name: String): List<JsonObject> {
    val el = element(name) ?: return emptyList()
    if (!el.isJsonArray) throw ServiceClientException.Decoding("field '$name' must be an array")
    return (el as JsonArray).map { item ->
        if (!item.isJsonObject) throw ServiceClientException.Decoding("field '$name' must contain objects")
        item.asJsonObject
    }
}

internal fun JsonObject.putIfNotNull(name: String, value: String?) {
    if (value != null) addProperty(name, value)
}

internal fun JsonObject.putIfNotNull(name: String, value: Number?) {
    if (value != null) addProperty(name, value)
}

internal fun JsonObject.putIfNotNull(name: String, value: Boolean?) {
    if (value != null) addProperty(name, value)
}

internal fun <T> enumById(values: Array<T>, id: String?, field: String, idOf: (T) -> String): T =
    values.firstOrNull { idOf(it) == id }
        ?: throw ServiceClientException.Decoding("unknown $field value '${id ?: ""}'")
