package com.glowpond.core

/** A parsed Server-Sent Event. */
data class ServerSentEvent(
    val event: String = "message",
    val data: String,
    val id: String? = null,
)

/** Incremental parser for the `text/event-stream` format used by ritual-stream. */
class SSEParser {
    private val pending = StringBuilder()
    private var eventName: String? = null
    private val dataLines = mutableListOf<String>()
    private var lastId: String? = null

    /** Feeds a chunk of stream text and returns any events completed by it. */
    fun feed(chunk: String): List<ServerSentEvent> {
        pending.append(chunk)
        val events = mutableListOf<ServerSentEvent>()
        var lineStart = 0
        var index = 0
        var consumed = 0
        while (index < pending.length) {
            val c = pending[index]
            if (c == '\n' || c == '\r') {
                if (c == '\r' && index + 1 == pending.length) {
                    break // Wait to see whether LF follows.
                }
                val line = pending.substring(lineStart, index)
                var next = index + 1
                if (c == '\r' && pending[next] == '\n') next += 1
                process(line)?.let(events::add)
                index = next
                lineStart = next
                consumed = next
                continue
            }
            index += 1
        }
        pending.delete(0, consumed)
        return events
    }

    /** Parses a complete stream body. */
    fun parseAll(text: String): List<ServerSentEvent> = feed(text) + finish()

    /** Flushes a trailing event that was not terminated by a blank line. */
    fun finish(): List<ServerSentEvent> {
        val events = mutableListOf<ServerSentEvent>()
        if (pending.isNotEmpty()) {
            var line = pending.toString()
            pending.setLength(0)
            if (line.endsWith("\r")) line = line.dropLast(1)
            process(line)?.let(events::add)
        }
        dispatch()?.let(events::add)
        return events
    }

    private fun process(line: String): ServerSentEvent? {
        if (line.isEmpty()) return dispatch()
        if (line.startsWith(":")) return null
        val colon = line.indexOf(':')
        val field: String
        var value: String
        if (colon >= 0) {
            field = line.substring(0, colon)
            value = line.substring(colon + 1)
            if (value.startsWith(" ")) value = value.substring(1)
        } else {
            field = line
            value = ""
        }
        when (field) {
            "event" -> eventName = value
            "data" -> dataLines.add(value)
            "id" -> if (!value.contains('\u0000')) lastId = value
        }
        return null
    }

    private fun dispatch(): ServerSentEvent? {
        try {
            if (dataLines.isEmpty()) return null
            return ServerSentEvent(event = eventName ?: "message", data = dataLines.joinToString("\n"), id = lastId)
        } finally {
            eventName = null
            dataLines.clear()
        }
    }

    companion object {
        fun parse(text: String): List<ServerSentEvent> = SSEParser().parseAll(text)
    }
}

/** A decoded ritual-stream event. */
sealed class RitualStreamEvent {
    data class Phase(val event: RitualPhaseEvent) : RitualStreamEvent()
    data class Complete(val event: RitualCompleteEvent) : RitualStreamEvent()
    data class Unknown(val event: ServerSentEvent) : RitualStreamEvent()

    companion object {
        fun decode(event: ServerSentEvent): RitualStreamEvent = when (event.event) {
            "phase" -> Phase(ServiceJson.decode(event.data, RitualPhaseEvent::fromJson))
            "complete" -> Complete(ServiceJson.decode(event.data, RitualCompleteEvent::fromJson))
            else -> Unknown(event)
        }
    }
}
