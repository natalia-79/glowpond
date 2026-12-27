package com.glowpond.core

import java.io.IOException
import java.net.URI
import java.net.URLEncoder
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.charset.StandardCharsets
import java.time.Duration

/** A minimal HTTP request used by the GlowPond service clients. */
data class HTTPRequest(
    val method: String,
    val url: URI,
    val headers: Map<String, String> = emptyMap(),
    val body: String? = null,
)

/** A minimal HTTP response returned by an [HTTPTransport]. */
data class HTTPResponse(
    val statusCode: Int,
    val headers: Map<String, String> = emptyMap(),
    val body: String = "",
) {
    /** Case-insensitive header lookup. */
    fun header(name: String): String? =
        headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }?.value
}

/** Abstraction over HTTP so clients can be exercised without a live network. */
fun interface HTTPTransport {
    /** Sends [request] and returns the response. Network failures surface as [ServiceClientException.Transport]. */
    fun send(request: HTTPRequest): HTTPResponse
}

/** Errors raised by GlowPond service clients. */
sealed class ServiceClientException(message: String, cause: Throwable? = null) : RuntimeException(message, cause) {
    class InvalidBaseUrl(val url: String) : ServiceClientException("invalid base URL: $url")
    class InvalidRequest(message: String) : ServiceClientException(message)
    class Transport(message: String, cause: Throwable? = null) : ServiceClientException(message, cause)
    class HttpStatus(val statusCode: Int, val serverMessage: String?) :
        ServiceClientException("HTTP $statusCode" + (serverMessage?.let { ": $it" } ?: ""))
    class Decoding(message: String, cause: Throwable? = null) : ServiceClientException(message, cause)
}

/** [java.net.http.HttpClient]-backed transport for Android and the JVM. */
class JdkHttpTransport(
    private val client: HttpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(10))
        .followRedirects(HttpClient.Redirect.NORMAL)
        .build(),
    private val requestTimeout: Duration = Duration.ofSeconds(30),
) : HTTPTransport {
    override fun send(request: HTTPRequest): HTTPResponse {
        val builder = HttpRequest.newBuilder(request.url).timeout(requestTimeout)
        val publisher = request.body?.let { HttpRequest.BodyPublishers.ofString(it, StandardCharsets.UTF_8) }
            ?: HttpRequest.BodyPublishers.noBody()
        builder.method(request.method, publisher)
        for ((key, value) in request.headers) {
            builder.header(key, value)
        }
        try {
            val response = client.send(builder.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8))
            val headers = LinkedHashMap<String, String>()
            for ((key, values) in response.headers().map()) {
                if (key != null && values.isNotEmpty()) headers[key] = values.joinToString(", ")
            }
            return HTTPResponse(response.statusCode(), headers, response.body() ?: "")
        } catch (e: IOException) {
            throw ServiceClientException.Transport(e.message ?: e.javaClass.simpleName, e)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            throw ServiceClientException.Transport("request interrupted", e)
        }
    }
}

internal object ServiceUrls {
    /** Joins [path] onto [baseUrl], preserving any base path prefix, and appends query parameters. */
    fun join(baseUrl: URI, path: String, query: List<Pair<String, String>> = emptyList()): URI {
        val scheme = baseUrl.scheme
        if (scheme == null || baseUrl.rawAuthority == null || !(scheme.equals("http", true) || scheme.equals("https", true))) {
            throw ServiceClientException.InvalidBaseUrl(baseUrl.toString())
        }
        var prefix = baseUrl.rawPath ?: ""
        while (prefix.endsWith("/")) prefix = prefix.dropLast(1)
        val queryText = if (query.isEmpty()) "" else "?" + query.joinToString("&") { (k, v) ->
            URLEncoder.encode(k, StandardCharsets.UTF_8) + "=" + URLEncoder.encode(v, StandardCharsets.UTF_8)
        }
        return try {
            URI(scheme + "://" + baseUrl.rawAuthority + prefix + path + queryText)
        } catch (e: Exception) {
            throw ServiceClientException.InvalidBaseUrl(baseUrl.toString())
        }
    }

    fun encodePathSegment(segment: String): String =
        URLEncoder.encode(segment, StandardCharsets.UTF_8).replace("+", "%20")
}

internal object DayKey {
    private val pattern = Regex("^\\d{4}-\\d{2}-\\d{2}$")

    fun isValid(day: String): Boolean {
        if (!pattern.matches(day)) return false
        val month = day.substring(5, 7).toInt()
        val dom = day.substring(8, 10).toInt()
        return month in 1..12 && dom in 1..31
    }
}
