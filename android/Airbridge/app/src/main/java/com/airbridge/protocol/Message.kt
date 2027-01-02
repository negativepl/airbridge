package com.airbridge.protocol

import org.json.JSONArray
import org.json.JSONObject

data class PhotoMeta(
    val id: String,
    val filename: String,
    val dateTaken: Long,
    val width: Int,
    val height: Int,
    val size: Long,
    val mimeType: String
)

data class FileEntry(
    val name: String,
    val relativePath: String,
    val isDirectory: Boolean,
    val size: Long,
    val modified: Long,
    val mimeType: String
)

data class SmsConversation(
    val threadId: String,
    val address: String,
    val displayName: String,
    val snippet: String,
    val date: Long,
    val messageCount: Int,
    val unreadCount: Int
)

data class SmsMessage(
    val id: String,
    val address: String,
    val body: String,
    val date: Long,
    val type: Int,
    val read: Boolean
)

/**
 * A device connected to the phone over Bluetooth that reports its battery.
 * [id] stays the same between connections; it is not the Bluetooth address.
 */
data class PhoneAccessory(
    val id: String,
    val name: String,
    /** "watch", "headphones", "speaker", "gamepad", "keyboard", "mouse", "car" or "other". */
    val type: String,
    val battery: Int,
)

data class DeviceInfo(
    val name: String,
    val model: String,
    val manufacturer: String,
    val androidVersion: String,
    val sdkInt: Int,
    val totalStorageBytes: Long,
    val freeStorageBytes: Long,
    val totalRamBytes: Long,
    val freeRamBytes: Long,
    val batteryPercent: Int,
    val batteryCharging: Boolean = false,
    val chargeTimeRemainingMs: Long = -1,
    val appVersion: String = "",
    /**
     * Whether a scan or photo asked for by the Mac can reach the user: the
     * capture screen opens on its own (display over other apps) or a
     * notification can offer it. False when neither is allowed.
     */
    val captureReady: Boolean = true,
    /** The watch among [accessories], for a Mac from before that list. */
    val wearableName: String? = null,
    val wearableBattery: Int? = null,
    /** This phone takes several files under one [Message.FileBatchOffer] (one question for all). */
    val batchOffers: Boolean = true,
    /** Every connected device that reports a battery. Null when the phone may not look. */
    val accessories: List<PhoneAccessory>? = null,
    /** The user has not granted Nearby devices, so [accessories] is unknown. */
    val accessoriesBlocked: Boolean = false,
)

/** The Mac's own system info — phone acts as a resource monitor for the computer. */
data class MacInfo(
    val name: String,
    val model: String,
    val chip: String,
    val osVersion: String,
    val cpuCores: Int,
    val cpuLoadPercent: Int,
    val totalRamBytes: Long,
    val usedRamBytes: Long,
    val totalStorageBytes: Long,
    val freeStorageBytes: Long,
    val batteryPercent: Int,
    val batteryCharging: Boolean,
    /** Milisekundy do pełnego naładowania; -1 gdy nieznane lub nie ładuje. */
    val chargeTimeRemainingMs: Long = -1,
    val onACPower: Boolean,
    val uptimeSeconds: Long,
    val appVersion: String = "",
    /** False when a shared link only comes to the Mac's island instead of opening there. */
    val opensLinks: Boolean = true,
)

enum class ContentType(val value: String) {
    PLAIN_TEXT("text/plain"),
    HTML("text/html"),
    PNG("image/png");

    companion object {
        fun fromValue(value: String): ContentType =
            entries.firstOrNull { it.value == value }
                ?: throw IllegalArgumentException("Unknown content type: $value")
    }
}

sealed class Message {

    abstract fun toJson(): String

    data class ClipboardUpdate(
        val sourceId: String,
        val contentType: ContentType,
        val data: String,
        val timestamp: Long = System.currentTimeMillis(),
        /** A link shared to the Mac: open it there instead of putting it on the clipboard. */
        val open: Boolean = false
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "clipboard_update")
            put("source_id", sourceId)
            put("content_type", contentType.value)
            put("data", data)
            put("timestamp", timestamp)
            // Only sent when set; a Mac that predates it reads a plain clipboard update.
            if (open) put("open", true)
        }.toString()
    }

    data class FileTransferStart(
        val sourceId: String,
        val transferId: String,
        val filename: String,
        val mimeType: String,
        val totalSize: Long,
        val totalChunks: Int,
        val timestamp: Long = System.currentTimeMillis()
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_transfer_start")
            put("source_id", sourceId)
            put("transfer_id", transferId)
            put("filename", filename)
            put("mime_type", mimeType)
            put("total_size", totalSize)
            put("total_chunks", totalChunks)
            put("timestamp", timestamp)
        }.toString()
    }

    data class FileChunk(
        val transferId: String,
        val chunkIndex: Int,
        val data: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_chunk")
            put("transfer_id", transferId)
            put("chunk_index", chunkIndex)
            put("data", data)
        }.toString()
    }

    data class FileChunkAck(
        val transferId: String,
        val chunkIndex: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_chunk_ack")
            put("transfer_id", transferId)
            put("chunk_index", chunkIndex)
        }.toString()
    }

    data class FileTransferComplete(
        val transferId: String,
        val checksumSha256: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_transfer_complete")
            put("transfer_id", transferId)
            put("checksum_sha256", checksumSha256)
        }.toString()
    }

    data class FileTransferOffer(
        val transferId: String,
        val filename: String,
        val mimeType: String,
        val fileSize: Long,
        val destinationDir: String? = null,
        /** Answers the Mac's capture request (scan / photo): the Mac accepts it without asking. */
        val captureId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_transfer_offer")
            put("transfer_id", transferId)
            put("filename", filename)
            put("mime_type", mimeType)
            put("file_size", fileSize)
            if (destinationDir != null) put("destination_dir", destinationDir)
            if (captureId != null) put("capture_id", captureId)
        }.toString()
    }

    /**
     * Mac -> phone: several files under one question. Answered with
     * [FileTransferAccept] / [FileTransferReject] carrying [batchId]; after an
     * accept each file is downloaded by its own transfer id, in order. The Mac
     * withdraws it with [FileTransferCancel] for [batchId].
     */
    data class FileBatchOffer(
        val batchId: String,
        val files: List<FileTransferOffer>,
        val destinationDir: String? = null
    ) : Message() {
        val totalSize: Long get() = files.sumOf { it.fileSize }

        override fun toJson(): String = JSONObject().apply {
            put("type", "file_batch_offer")
            put("batch_id", batchId)
            put("files", org.json.JSONArray().apply {
                files.forEach { f ->
                    put(JSONObject().apply {
                        put("transfer_id", f.transferId)
                        put("filename", f.filename)
                        put("mime_type", f.mimeType)
                        put("file_size", f.fileSize)
                    })
                }
            })
            if (destinationDir != null) put("destination_dir", destinationDir)
        }.toString()
    }

    data class FileTransferAccept(
        val transferId: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_transfer_accept")
            put("transfer_id", transferId)
        }.toString()
    }

    data class FileTransferReject(
        val transferId: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_transfer_reject")
            put("transfer_id", transferId)
        }.toString()
    }

    data class PairRequest(
        val deviceName: String,
        val publicKey: String,
        val pairingToken: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "pair_request")
            put("device_name", deviceName)
            put("public_key", publicKey)
            put("pairing_token", pairingToken)
        }.toString()
    }

    data class PairResponse(
        val deviceName: String,
        val publicKey: String,
        val accepted: Boolean,
        val mirrorPort: Int? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "pair_response")
            put("device_name", deviceName)
            put("public_key", publicKey)
            put("accepted", accepted)
            if (mirrorPort != null) put("mirror_port", mirrorPort)
        }.toString()
    }

    data class Ping(
        val timestamp: Long = System.currentTimeMillis()
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "ping")
            put("timestamp", timestamp)
        }.toString()
    }

    data class Pong(
        val timestamp: Long
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "pong")
            put("timestamp", timestamp)
        }.toString()
    }

    data class AuthRequest(
        val publicKey: String,
        val signature: String,
        val timestamp: Long,
        val protocolVersion: Int = PROTOCOL_VERSION
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "auth_request")
            put("public_key", publicKey)
            put("signature", signature)
            put("timestamp", timestamp)
            put("protocol_version", protocolVersion)
        }.toString()
    }

    data class AuthResponse(
        val accepted: Boolean,
        val reason: String? = null,
        val mirrorPort: Int? = null,
        val protocolVersion: Int = PROTOCOL_VERSION
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "auth_response")
            put("accepted", accepted)
            if (reason != null) put("reason", reason)
            if (mirrorPort != null) put("mirror_port", mirrorPort)
            put("protocol_version", protocolVersion)
        }.toString()
    }

    data class GalleryRequest(
        val page: Int,
        val pageSize: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_request")
            put("page", page)
            put("page_size", pageSize)
        }.toString()
    }

    data class GalleryResponse(
        val photos: List<PhotoMeta>,
        val totalCount: Int,
        val page: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_response")
            put("total_count", totalCount)
            put("page", page)
            put("photos", JSONArray().apply {
                photos.forEach { photo ->
                    put(JSONObject().apply {
                        put("id", photo.id)
                        put("filename", photo.filename)
                        put("date_taken", photo.dateTaken)
                        put("width", photo.width)
                        put("height", photo.height)
                        put("size", photo.size)
                        put("mime_type", photo.mimeType)
                    })
                }
            })
        }.toString()
    }

    data class GalleryThumbnailRequest(
        val photoId: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_thumbnail_request")
            put("photo_id", photoId)
        }.toString()
    }

    data class GalleryThumbnailResponse(
        val photoId: String,
        val data: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_thumbnail_response")
            put("photo_id", photoId)
            put("data", data)
        }.toString()
    }

    data class GalleryPreviewRequest(
        val photoId: String,
        val maxSize: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_preview_request")
            put("photo_id", photoId)
            put("max_size", maxSize)
        }.toString()
    }

    data class GalleryPreviewResponse(
        val photoId: String,
        val data: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_preview_response")
            put("photo_id", photoId)
            put("data", data)
        }.toString()
    }

    data class GalleryDownloadRequest(
        val photoId: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_download_request")
            put("photo_id", photoId)
        }.toString()
    }

    /** Mac -> phone: delete this photo from the library (the phone asks its user first). */
    data class GalleryDeleteRequest(
        val photoId: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_delete_request")
            put("photo_id", photoId)
        }.toString()
    }

    data class GalleryDeleteResponse(
        val photoId: String,
        val success: Boolean,
        val error: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "gallery_delete_response")
            put("photo_id", photoId)
            put("success", success)
            if (error != null) put("error", error)
        }.toString()
    }

    data class FilesListRequest(
        val path: String,
        val page: Int,
        val pageSize: Int,
        val sortBy: String = "name",
        val sortDir: String = "asc",
        val foldersFirst: Boolean = true,
        val query: String = "",
        /** Sent back with the listing, so the Mac can tell it from an earlier one. */
        val requestId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "files_list_request")
            put("path", path)
            put("page", page)
            put("page_size", pageSize)
            put("sort_by", sortBy)
            put("sort_dir", sortDir)
            put("folders_first", foldersFirst)
            put("query", query)
            if (requestId != null) put("request_id", requestId)
        }.toString()
    }

    data class FilesListResponse(
        val path: String,
        val entries: List<FileEntry>,
        val totalCount: Int,
        val page: Int,
        val needsPermission: Boolean,
        val requestId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "files_list_response")
            put("path", path)
            put("total_count", totalCount)
            put("page", page)
            put("needs_permission", needsPermission)
            if (requestId != null) put("request_id", requestId)
            put("entries", JSONArray().apply {
                entries.forEach { e ->
                    put(JSONObject().apply {
                        put("name", e.name)
                        put("relative_path", e.relativePath)
                        put("is_directory", e.isDirectory)
                        put("size", e.size)
                        put("modified", e.modified)
                        put("mime_type", e.mimeType)
                    })
                }
            })
        }.toString()
    }

    data class MacFilesListRequest(
        val path: String, val page: Int, val pageSize: Int,
        val sortBy: String = "name", val sortDir: String = "asc",
        val foldersFirst: Boolean = true, val query: String = ""
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_files_list_request")
            put("path", path); put("page", page); put("page_size", pageSize)
            put("sort_by", sortBy); put("sort_dir", sortDir)
            put("folders_first", foldersFirst); put("query", query)
        }.toString()
    }

    data class MacFilesListResponse(
        val path: String, val entries: List<FileEntry>,
        val totalCount: Int, val page: Int, val needsPermission: Boolean
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_files_list_response")
            put("path", path); put("total_count", totalCount)
            put("page", page); put("needs_permission", needsPermission)
            put("entries", JSONArray().apply {
                entries.forEach { e ->
                    put(JSONObject().apply {
                        put("name", e.name); put("relative_path", e.relativePath)
                        put("is_directory", e.isDirectory); put("size", e.size)
                        put("modified", e.modified); put("mime_type", e.mimeType)
                    })
                }
            })
        }.toString()
    }

    data class MacFileThumbnailRequest(val path: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_file_thumbnail_request"); put("path", path)
        }.toString()
    }

    data class MacFileThumbnailResponse(val path: String, val data: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_file_thumbnail_response"); put("path", path); put("data", data)
        }.toString()
    }

    data class MacFolderStatsRequest(val path: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_folder_stats_request"); put("path", path)
        }.toString()
    }

    data class MacFolderStatsResponse(
        val path: String, val dirCount: Int, val fileCount: Int, val totalSize: Long
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_folder_stats_response"); put("path", path)
            put("dir_count", dirCount); put("file_count", fileCount); put("total_size", totalSize)
        }.toString()
    }

    data class MacFileDownloadRequest(val transferId: String, val path: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_file_download_request"); put("transfer_id", transferId); put("path", path)
        }.toString()
    }

    data class MacFileDownloadReady(
        val transferId: String, val filename: String, val mimeType: String, val fileSize: Long
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_file_download_ready"); put("transfer_id", transferId)
            put("filename", filename); put("mime_type", mimeType); put("file_size", fileSize)
        }.toString()
    }

    data class FileThumbnailRequest(
        val path: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_thumbnail_request")
            put("path", path)
        }.toString()
    }

    data class FileThumbnailResponse(
        val path: String,
        val data: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_thumbnail_response")
            put("path", path)
            put("data", data)
        }.toString()
    }

    data class FileDownloadRequest(
        val transferId: String,
        val path: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_download_request")
            put("transfer_id", transferId)
            put("path", path)
        }.toString()
    }

    data class FileDeleteRequest(
        val path: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_delete_request")
            put("path", path)
        }.toString()
    }

    data class FileDeleteResponse(
        val path: String,
        val success: Boolean,
        val error: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_delete_response")
            put("path", path)
            put("success", success)
            if (error != null) put("error", error)
        }.toString()
    }

    /** [query], when not blank, asks for the conversations it appears in. */
    data class SmsConversationsRequest(
        val page: Int,
        val pageSize: Int,
        val query: String = "",
        val requestId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_conversations_request")
            put("page", page)
            put("page_size", pageSize)
            if (query.isNotEmpty()) put("query", query)
            if (requestId != null) put("request_id", requestId)
        }.toString()
    }

    data class SmsConversationsResponse(
        val conversations: List<SmsConversation>,
        val totalCount: Int,
        val page: Int,
        val needsPermission: Boolean = false,
        val requestId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_conversations_response")
            if (needsPermission) put("needs_permission", true)
            if (requestId != null) put("request_id", requestId)
            put("total_count", totalCount)
            put("page", page)
            put("conversations", JSONArray().apply {
                conversations.forEach { c ->
                    put(JSONObject().apply {
                        put("thread_id", c.threadId)
                        put("address", c.address)
                        put("display_name", c.displayName)
                        put("snippet", c.snippet)
                        put("date", c.date)
                        put("message_count", c.messageCount)
                        put("unread_count", c.unreadCount)
                    })
                }
            })
        }.toString()
    }

    data class SmsMessagesRequest(
        val threadId: String,
        val page: Int,
        val pageSize: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_messages_request")
            put("thread_id", threadId)
            put("page", page)
            put("page_size", pageSize)
        }.toString()
    }

    data class SmsMessagesResponse(
        val threadId: String,
        val messages: List<SmsMessage>,
        val totalCount: Int,
        val page: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_messages_response")
            put("thread_id", threadId)
            put("total_count", totalCount)
            put("page", page)
            put("messages", JSONArray().apply {
                messages.forEach { m ->
                    put(JSONObject().apply {
                        put("id", m.id)
                        put("address", m.address)
                        put("body", m.body)
                        put("date", m.date)
                        put("type", m.type)
                        put("read", m.read)
                    })
                }
            })
        }.toString()
    }

    data class SmsSendRequest(
        val address: String,
        val body: String,
        val requestId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_send_request")
            if (requestId != null) put("request_id", requestId)
            put("address", address)
            put("body", body)
        }.toString()
    }

    data class SmsSendResponse(
        val success: Boolean,
        val error: String?,
        val requestId: String? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_send_response")
            put("success", success)
            if (error != null) put("error", error)
            if (requestId != null) put("request_id", requestId)
        }.toString()
    }

    /** Phone to Mac: an SMS came, went, was read or deleted. Says only that. */
    data object SmsChanged : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "sms_changed")
        }.toString()
    }

    data class MirrorStartRequest(
        val token: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mirror_start_request")
            put("token", token)
        }.toString()
    }

    data object MirrorStop : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mirror_stop")
        }.toString()
    }

    data object PhoneRing : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "phone_ring")
        }.toString()
    }

    data object PhoneRingStop : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "phone_ring_stop")
        }.toString()
    }

    /** Both directions: connection state of the user-selected headphones on the
     *  sending side, so each device knows where the headphones currently are. */
    data class HeadphoneState(
        val connected: Boolean,
        val address: String,
        val name: String,
        val audioActive: Boolean? = null
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "headphone_state")
            put("connected", connected)
            put("address", address)
            put("name", name)
            if (audioActive != null) put("audio_active", audioActive)
        }.toString()
    }

    /** Either direction: "take the headphones back", used for the Move-back action
     *  from an auto-switch notification, bypassing cooldowns. */
    /** Either direction: the sender removed this pairing; the receiver forgets it too and disconnects. */
    data object Unpair : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "unpair")
        }.toString()
    }

    data object HeadphoneTakeoverRequest : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "headphone_takeover_request")
        }.toString()
    }

    /** Either direction: cancel an in-flight or pending file transfer. */
    data class FileTransferCancel(
        val transferId: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "file_transfer_cancel")
            put("transfer_id", transferId)
        }.toString()
    }

    /** Both directions: "release the headphones, I am taking them over". */
    data class HeadphoneReleaseRequest(
        val address: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "headphone_release_request")
            put("address", address)
        }.toString()
    }

    /** Reply to HeadphoneReleaseRequest, sent after the local disconnect finished. */
    data class HeadphoneReleaseResponse(
        val ok: Boolean,
        val error: String?
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "headphone_release_response")
            put("ok", ok)
            if (error != null) put("error", error)
        }.toString()
    }

    /** Mac -> phone: "show MY screen on your phone" (reverse mirror).
     *  mode: 0 = mirror Mac main display, 1 = virtual display shaped to phone. */
    data class ReverseMirrorStart(
        val token: String,
        val mode: Int
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "reverse_mirror_start")
            put("token", token)
            put("mode", mode)
        }.toString()
    }

    data class MirrorError(
        val reason: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mirror_error")
            put("reason", reason)
        }.toString()
    }

    data object DeviceInfoRequest : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "device_info_request")
        }.toString()
    }

    data object WallpaperRequest : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "wallpaper_request")
        }.toString()
    }

    data class WallpaperResponse(
        val imageBase64: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "wallpaper_response")
            put("image", imageBase64)
        }.toString()
    }

    data object MacInfoRequest : Message() {
        override fun toJson(): String = JSONObject().apply { put("type", "mac_info_request") }.toString()
    }

    data class MacInfoResponse(val info: MacInfo) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_info_response")
            put("info", JSONObject().apply {
                put("name", info.name)
                put("model", info.model)
                put("chip", info.chip)
                put("os_version", info.osVersion)
                put("cpu_cores", info.cpuCores)
                put("cpu_load_percent", info.cpuLoadPercent)
                put("total_ram_bytes", info.totalRamBytes)
                put("used_ram_bytes", info.usedRamBytes)
                put("total_storage_bytes", info.totalStorageBytes)
                put("free_storage_bytes", info.freeStorageBytes)
                put("battery_percent", info.batteryPercent)
                put("battery_charging", info.batteryCharging)
                put("charge_time_remaining_ms", info.chargeTimeRemainingMs)
                put("on_ac_power", info.onACPower)
                put("uptime_seconds", info.uptimeSeconds)
                put("app_version", info.appVersion)
                put("opens_links", info.opensLinks)
            })
        }.toString()
    }

    data object MacWallpaperRequest : Message() {
        override fun toJson(): String = JSONObject().apply { put("type", "mac_wallpaper_request") }.toString()
    }

    data class MacWallpaperResponse(val imageBase64: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "mac_wallpaper_response")
            put("image", imageBase64)
        }.toString()
    }

    data class DeviceInfoResponse(
        val info: DeviceInfo
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "device_info_response")
            put("info", JSONObject().apply {
                put("name", info.name)
                put("model", info.model)
                put("manufacturer", info.manufacturer)
                put("android_version", info.androidVersion)
                put("sdk_int", info.sdkInt)
                put("total_storage_bytes", info.totalStorageBytes)
                put("free_storage_bytes", info.freeStorageBytes)
                put("total_ram_bytes", info.totalRamBytes)
                put("free_ram_bytes", info.freeRamBytes)
                put("battery_percent", info.batteryPercent)
                put("battery_charging", info.batteryCharging)
                put("charge_time_remaining_ms", info.chargeTimeRemainingMs)
                put("app_version", info.appVersion)
                put("capture_ready", info.captureReady)
                put("batch_offers", info.batchOffers)
                if (info.wearableName != null && info.wearableBattery != null) {
                    put("wearable_name", info.wearableName)
                    put("wearable_battery", info.wearableBattery)
                }
                if (info.accessoriesBlocked) put("accessories_blocked", true)
                info.accessories?.let { list ->
                    put("accessories", org.json.JSONArray().apply {
                        list.forEach { a ->
                            put(JSONObject().apply {
                                put("id", a.id)
                                put("name", a.name)
                                put("type", a.type)
                                put("battery", a.battery)
                            })
                        }
                    })
                }
            })
        }.toString()
    }

    data class FolderStatsRequest(
        val path: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "folder_stats_request")
            put("path", path)
        }.toString()
    }

    data class FolderStatsResponse(
        val path: String,
        val dirCount: Int,
        val fileCount: Int,
        val totalSize: Long
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "folder_stats_response")
            put("path", path)
            put("dir_count", dirCount)
            put("file_count", fileCount)
            put("total_size", totalSize)
        }.toString()
    }

    data class NotificationPosted(
        val packageName: String,
        val appName: String,
        val title: String,
        val text: String,
        val timestamp: Long,
        val appIcon: String = "",
        val notificationKey: String = "",
        val canReply: Boolean = false
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "notification_posted")
            put("package_name", packageName)
            put("app_name", appName)
            put("title", title)
            put("text", text)
            put("timestamp", timestamp)
            put("app_icon", appIcon)
            put("notification_key", notificationKey)
            put("can_reply", canReply)
        }.toString()
    }

    data class NotificationReply(
        val notificationKey: String,
        val text: String
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "notification_reply")
            put("notification_key", notificationKey)
            put("text", text)
        }.toString()
    }

    /**
     * Phone → Mac: another app's Live Update was posted or changed. [progress] is
     * 0…1, null without one; [timerAt] is the moment a timer counts from (or
     * down to, with [countsDown]), 0 without one.
     */
    data class LiveUpdate(
        val key: String,
        val packageName: String,
        val appName: String,
        val title: String,
        val text: String,
        val shortText: String = "",
        val progress: Double? = null,
        val timerAt: Long = 0L,
        val countsDown: Boolean = false,
        val appIcon: String = "",
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "live_update")
            put("notification_key", key)
            put("package_name", packageName)
            put("app_name", appName)
            put("title", title)
            put("text", text)
            put("short_text", shortText)
            progress?.let { put("progress", it) }
            if (timerAt > 0) put("timer_at", timerAt)
            if (countsDown) put("counts_down", true)
            put("app_icon", appIcon)
        }.toString()
    }

    /** Phone → Mac: that Live Update is over. */
    data class LiveUpdateEnded(val key: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "live_update_ended")
            put("notification_key", key)
        }.toString()
    }

    /** Phone → Mac: a call is ringing. `callId` is the phone's notification key. */
    data class CallIncoming(
        val callId: String,
        val caller: String,
        val canAnswer: Boolean,
        val canDecline: Boolean
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "call_incoming")
            put("call_id", callId)
            put("caller", caller)
            put("can_answer", canAnswer)
            put("can_decline", canDecline)
        }.toString()
    }

    /** Phone → Mac: the ringing call was answered and is in progress on the phone. */
    data class CallActive(val callId: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "call_active")
            put("call_id", callId)
        }.toString()
    }

    /** Phone → Mac: the call is over: declined, the caller hung up, or a call in progress ended. */
    data class CallEnded(val callId: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "call_ended")
            put("call_id", callId)
        }.toString()
    }

    /**
     * Mac → phone: press Answer or Decline on the ringing call. With
     * `moveHeadphones` the Mac had the headphones, and they move to the phone
     * so the call is heard in them.
     */
    data class CallAction(val callId: String, val answer: Boolean, val moveHeadphones: Boolean) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "call_action")
            put("call_id", callId)
            put("action", if (answer) "answer" else "decline")
            put("move_headphones", moveHeadphones)
        }.toString()
    }

    /** Mac → phone: open the document scanner (`scan = true`) or the camera; the result comes back as a file offer with `captureId`. */
    data class CaptureRequest(val requestId: String, val scan: Boolean) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "capture_request")
            put("request_id", requestId)
            put("mode", if (scan) "scan" else "photo")
        }.toString()
    }

    /** Mac → phone: send the clipboard as it is now; answered with [ClipboardResponse]. */
    data class ClipboardRequest(val requestId: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "clipboard_request")
            put("request_id", requestId)
        }.toString()
    }

    /**
     * Phone → Mac: the clipboard asked for. [text] is set only with `status`
     * "ok"; the other values say why there is none (see docs/protocol.md).
     * [sensitive] marks a password or similar, which the Mac keeps out of its history.
     */
    data class ClipboardResponse(
        val requestId: String,
        val status: String,
        val text: String? = null,
        val sensitive: Boolean = false,
    ) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "clipboard_response")
            put("request_id", requestId)
            put("status", status)
            if (text != null) put("text", text)
            if (sensitive) put("sensitive", true)
        }.toString()
    }

    /** Phone → Mac: the scanner or camera was closed without a result. */
    data class CaptureCancelled(val requestId: String) : Message() {
        override fun toJson(): String = JSONObject().apply {
            put("type", "capture_cancelled")
            put("request_id", requestId)
        }.toString()
    }

    companion object {
        /** Version of the Airbridge wire protocol this build speaks. Included in
         *  the pairing QR payload and the auth handshake; peers that omit the
         *  field are treated as version 1. */
        const val PROTOCOL_VERSION = 1

        fun fromJson(json: String): Message {
            val obj = JSONObject(json)
            return when (val type = obj.getString("type")) {
                "clipboard_update" -> ClipboardUpdate(
                    sourceId = obj.getString("source_id"),
                    contentType = ContentType.fromValue(obj.getString("content_type")),
                    data = obj.getString("data"),
                    timestamp = obj.getLong("timestamp")
                )
                "file_transfer_start" -> FileTransferStart(
                    sourceId = obj.getString("source_id"),
                    transferId = obj.getString("transfer_id"),
                    filename = obj.getString("filename"),
                    mimeType = obj.getString("mime_type"),
                    totalSize = obj.getLong("total_size"),
                    totalChunks = obj.getInt("total_chunks"),
                    timestamp = obj.getLong("timestamp")
                )
                "file_chunk" -> FileChunk(
                    transferId = obj.getString("transfer_id"),
                    chunkIndex = obj.getInt("chunk_index"),
                    data = obj.getString("data")
                )
                "file_chunk_ack" -> FileChunkAck(
                    transferId = obj.getString("transfer_id"),
                    chunkIndex = obj.getInt("chunk_index")
                )
                "file_transfer_complete" -> FileTransferComplete(
                    transferId = obj.getString("transfer_id"),
                    checksumSha256 = obj.getString("checksum_sha256")
                )
                "file_transfer_offer" -> FileTransferOffer(
                    transferId = obj.getString("transfer_id"),
                    filename = obj.getString("filename"),
                    mimeType = obj.getString("mime_type"),
                    fileSize = obj.getLong("file_size"),
                    destinationDir = if (obj.has("destination_dir")) obj.getString("destination_dir") else null,
                    captureId = if (obj.has("capture_id")) obj.getString("capture_id") else null
                )
                "file_batch_offer" -> {
                    val destinationDir = if (obj.has("destination_dir")) obj.getString("destination_dir") else null
                    val array = obj.getJSONArray("files")
                    FileBatchOffer(
                        batchId = obj.getString("batch_id"),
                        files = (0 until array.length()).map { i ->
                            val f = array.getJSONObject(i)
                            FileTransferOffer(
                                transferId = f.getString("transfer_id"),
                                filename = f.getString("filename"),
                                mimeType = f.getString("mime_type"),
                                fileSize = f.getLong("file_size"),
                                destinationDir = destinationDir
                            )
                        },
                        destinationDir = destinationDir
                    )
                }
                "file_transfer_accept" -> FileTransferAccept(
                    transferId = obj.getString("transfer_id")
                )
                "file_transfer_reject" -> FileTransferReject(
                    transferId = obj.getString("transfer_id")
                )
                "pair_request" -> PairRequest(
                    deviceName = obj.getString("device_name"),
                    publicKey = obj.getString("public_key"),
                    pairingToken = obj.getString("pairing_token")
                )
                "pair_response" -> PairResponse(
                    deviceName = obj.getString("device_name"),
                    publicKey = obj.getString("public_key"),
                    accepted = obj.getBoolean("accepted"),
                    mirrorPort = if (obj.has("mirror_port")) obj.getInt("mirror_port") else null
                )
                "ping" -> Ping(timestamp = obj.getLong("timestamp"))
                "pong" -> Pong(timestamp = obj.getLong("timestamp"))
                "auth_request" -> AuthRequest(
                    publicKey = obj.getString("public_key"),
                    signature = obj.getString("signature"),
                    timestamp = obj.getLong("timestamp"),
                    protocolVersion = obj.optInt("protocol_version", 1)
                )
                "auth_response" -> AuthResponse(
                    accepted = obj.getBoolean("accepted"),
                    reason = if (obj.has("reason")) obj.getString("reason") else null,
                    mirrorPort = if (obj.has("mirror_port")) obj.getInt("mirror_port") else null,
                    protocolVersion = obj.optInt("protocol_version", 1)
                )
                "gallery_request" -> GalleryRequest(
                    page = obj.optInt("page", 0),
                    pageSize = obj.optInt("page_size", 50)
                )
                "gallery_response" -> {
                    val photosArray = obj.getJSONArray("photos")
                    val photos = (0 until photosArray.length()).map { i ->
                        val p = photosArray.getJSONObject(i)
                        PhotoMeta(
                            id = p.getString("id"),
                            filename = p.getString("filename"),
                            dateTaken = p.getLong("date_taken"),
                            width = p.getInt("width"),
                            height = p.getInt("height"),
                            size = p.getLong("size"),
                            mimeType = p.getString("mime_type")
                        )
                    }
                    GalleryResponse(
                        photos = photos,
                        totalCount = obj.getInt("total_count"),
                        page = obj.getInt("page")
                    )
                }
                "gallery_thumbnail_request" -> GalleryThumbnailRequest(
                    photoId = obj.getString("photo_id")
                )
                "gallery_thumbnail_response" -> GalleryThumbnailResponse(
                    photoId = obj.getString("photo_id"),
                    data = obj.getString("data")
                )
                "gallery_preview_request" -> GalleryPreviewRequest(
                    photoId = obj.getString("photo_id"),
                    maxSize = obj.optInt("max_size", 1920)
                )
                "gallery_preview_response" -> GalleryPreviewResponse(
                    photoId = obj.getString("photo_id"),
                    data = obj.getString("data")
                )
                "gallery_download_request" -> GalleryDownloadRequest(
                    photoId = obj.getString("photo_id")
                )
                "gallery_delete_request" -> GalleryDeleteRequest(
                    photoId = obj.getString("photo_id")
                )
                "gallery_delete_response" -> GalleryDeleteResponse(
                    photoId = obj.getString("photo_id"),
                    success = obj.getBoolean("success"),
                    error = if (obj.has("error")) obj.getString("error") else null
                )
                "files_list_request" -> FilesListRequest(
                    path = obj.getString("path"),
                    page = obj.optInt("page", 0),
                    pageSize = obj.optInt("page_size", 200),
                    sortBy = obj.optString("sort_by", "name"),
                    sortDir = obj.optString("sort_dir", "asc"),
                    foldersFirst = obj.optBoolean("folders_first", true),
                    query = obj.optString("query", ""),
                    requestId = if (obj.has("request_id")) obj.getString("request_id") else null
                )
                "files_list_response" -> {
                    val arr = obj.getJSONArray("entries")
                    val entries = (0 until arr.length()).map { i ->
                        val e = arr.getJSONObject(i)
                        FileEntry(
                            name = e.getString("name"),
                            relativePath = e.getString("relative_path"),
                            isDirectory = e.getBoolean("is_directory"),
                            size = e.getLong("size"),
                            modified = e.getLong("modified"),
                            mimeType = e.getString("mime_type")
                        )
                    }
                    FilesListResponse(
                        path = obj.getString("path"),
                        entries = entries,
                        totalCount = obj.getInt("total_count"),
                        page = obj.getInt("page"),
                        needsPermission = obj.getBoolean("needs_permission"),
                        requestId = if (obj.has("request_id")) obj.getString("request_id") else null
                    )
                }
                "file_thumbnail_request" -> FileThumbnailRequest(path = obj.getString("path"))
                "file_thumbnail_response" -> FileThumbnailResponse(
                    path = obj.getString("path"),
                    data = obj.getString("data")
                )
                "file_download_request" -> FileDownloadRequest(
                    transferId = obj.getString("transfer_id"),
                    path = obj.getString("path")
                )
                "file_delete_request" -> FileDeleteRequest(
                    path = obj.getString("path")
                )
                "file_delete_response" -> FileDeleteResponse(
                    path = obj.getString("path"),
                    success = obj.getBoolean("success"),
                    error = if (obj.has("error")) obj.getString("error") else null
                )
                "sms_conversations_request" -> SmsConversationsRequest(
                    page = obj.optInt("page", 0),
                    pageSize = obj.optInt("page_size", 30),
                    query = obj.optString("query", ""),
                    requestId = if (obj.has("request_id")) obj.getString("request_id") else null
                )
                "sms_conversations_response" -> {
                    val convArray = obj.getJSONArray("conversations")
                    val convos = (0 until convArray.length()).map { i ->
                        val c = convArray.getJSONObject(i)
                        SmsConversation(
                            threadId = c.getString("thread_id"),
                            address = c.getString("address"),
                            displayName = c.getString("display_name"),
                            snippet = c.getString("snippet"),
                            date = c.getLong("date"),
                            messageCount = c.getInt("message_count"),
                            unreadCount = c.getInt("unread_count")
                        )
                    }
                    SmsConversationsResponse(
                        conversations = convos,
                        totalCount = obj.getInt("total_count"),
                        page = obj.getInt("page"),
                        needsPermission = obj.optBoolean("needs_permission", false),
                        requestId = if (obj.has("request_id")) obj.getString("request_id") else null
                    )
                }
                "sms_messages_request" -> SmsMessagesRequest(
                    threadId = obj.getString("thread_id"),
                    page = obj.optInt("page", 0),
                    pageSize = obj.optInt("page_size", 30)
                )
                "sms_messages_response" -> {
                    val msgsArray = obj.getJSONArray("messages")
                    val msgs = (0 until msgsArray.length()).map { i ->
                        val m = msgsArray.getJSONObject(i)
                        SmsMessage(
                            id = m.getString("id"),
                            address = m.getString("address"),
                            body = m.getString("body"),
                            date = m.getLong("date"),
                            type = m.getInt("type"),
                            read = m.getBoolean("read")
                        )
                    }
                    SmsMessagesResponse(
                        threadId = obj.getString("thread_id"),
                        messages = msgs,
                        totalCount = obj.getInt("total_count"),
                        page = obj.getInt("page")
                    )
                }
                "sms_send_request" -> SmsSendRequest(
                    address = obj.getString("address"),
                    body = obj.getString("body"),
                    requestId = if (obj.has("request_id")) obj.getString("request_id") else null
                )
                "sms_send_response" -> SmsSendResponse(
                    success = obj.getBoolean("success"),
                    error = if (obj.has("error")) obj.getString("error") else null,
                    requestId = if (obj.has("request_id")) obj.getString("request_id") else null
                )
                "sms_changed" -> SmsChanged
                "mirror_start_request" -> MirrorStartRequest(
                    token = obj.getString("token")
                )
                "mirror_stop" -> MirrorStop
                "phone_ring" -> PhoneRing
                "phone_ring_stop" -> PhoneRingStop
                "headphone_state" -> HeadphoneState(
                    connected = obj.getBoolean("connected"),
                    address = obj.getString("address"),
                    name = obj.getString("name"),
                    audioActive = if (obj.has("audio_active")) obj.getBoolean("audio_active") else null
                )
                "headphone_takeover_request" -> HeadphoneTakeoverRequest
                "unpair" -> Unpair
                "file_transfer_cancel" -> FileTransferCancel(
                    transferId = obj.getString("transfer_id")
                )
                "headphone_release_request" -> HeadphoneReleaseRequest(
                    address = obj.getString("address")
                )
                "headphone_release_response" -> HeadphoneReleaseResponse(
                    ok = obj.getBoolean("ok"),
                    error = if (obj.has("error")) obj.getString("error") else null
                )
                "reverse_mirror_start" -> ReverseMirrorStart(
                    token = obj.getString("token"),
                    mode = if (obj.has("mode")) obj.getInt("mode") else 0
                )
                "mirror_error" -> MirrorError(
                    reason = obj.getString("reason")
                )
                "device_info_request" -> DeviceInfoRequest
                "device_info_response" -> {
                    val o = obj.getJSONObject("info")
                    DeviceInfoResponse(DeviceInfo(
                        name = o.getString("name"),
                        model = o.getString("model"),
                        manufacturer = o.getString("manufacturer"),
                        androidVersion = o.getString("android_version"),
                        sdkInt = o.getInt("sdk_int"),
                        totalStorageBytes = o.getLong("total_storage_bytes"),
                        freeStorageBytes = o.getLong("free_storage_bytes"),
                        totalRamBytes = o.getLong("total_ram_bytes"),
                        freeRamBytes = o.getLong("free_ram_bytes"),
                        batteryPercent = o.getInt("battery_percent"),
                        batteryCharging = o.optBoolean("battery_charging", false),
                        chargeTimeRemainingMs = o.optLong("charge_time_remaining_ms", -1),
                        appVersion = o.optString("app_version", ""),
                        captureReady = o.optBoolean("capture_ready", true),
                        batchOffers = o.optBoolean("batch_offers", false),
                        wearableName = if (o.has("wearable_name")) o.getString("wearable_name") else null,
                        wearableBattery = if (o.has("wearable_battery")) o.getInt("wearable_battery") else null,
                        accessories = o.optJSONArray("accessories")?.let { array ->
                            (0 until array.length()).map { i ->
                                val a = array.getJSONObject(i)
                                PhoneAccessory(a.getString("id"), a.getString("name"), a.getString("type"), a.getInt("battery"))
                            }
                        },
                        accessoriesBlocked = o.optBoolean("accessories_blocked", false)
                    ))
                }
                "wallpaper_request" -> WallpaperRequest
                "wallpaper_response" -> WallpaperResponse(obj.getString("image"))
                "mac_info_request" -> MacInfoRequest
                "mac_wallpaper_request" -> MacWallpaperRequest
                "mac_info_response" -> {
                    val o = obj.getJSONObject("info")
                    MacInfoResponse(MacInfo(
                        name = o.getString("name"),
                        model = o.getString("model"),
                        chip = o.getString("chip"),
                        osVersion = o.getString("os_version"),
                        cpuCores = o.getInt("cpu_cores"),
                        cpuLoadPercent = o.optInt("cpu_load_percent", 0),
                        totalRamBytes = o.getLong("total_ram_bytes"),
                        usedRamBytes = o.getLong("used_ram_bytes"),
                        totalStorageBytes = o.getLong("total_storage_bytes"),
                        freeStorageBytes = o.getLong("free_storage_bytes"),
                        batteryPercent = o.getInt("battery_percent"),
                        batteryCharging = o.optBoolean("battery_charging", false),
                        chargeTimeRemainingMs = o.optLong("charge_time_remaining_ms", -1),
                        onACPower = o.optBoolean("on_ac_power", false),
                        uptimeSeconds = o.optLong("uptime_seconds", 0),
                        appVersion = o.optString("app_version", ""),
                        opensLinks = o.optBoolean("opens_links", true)
                    ))
                }
                "mac_wallpaper_response" -> MacWallpaperResponse(obj.getString("image"))
                "folder_stats_request" -> FolderStatsRequest(
                    path = obj.getString("path")
                )
                "folder_stats_response" -> FolderStatsResponse(
                    path = obj.getString("path"),
                    dirCount = obj.getInt("dir_count"),
                    fileCount = obj.getInt("file_count"),
                    totalSize = obj.getLong("total_size")
                )
                "notification_posted" -> NotificationPosted(
                    packageName = obj.getString("package_name"),
                    appName = obj.getString("app_name"),
                    title = obj.getString("title"),
                    text = obj.getString("text"),
                    timestamp = obj.getLong("timestamp"),
                    appIcon = obj.optString("app_icon", ""),
                    notificationKey = obj.optString("notification_key", ""),
                    canReply = obj.optBoolean("can_reply", false)
                )
                "live_update" -> LiveUpdate(
                    key = obj.getString("notification_key"),
                    packageName = obj.getString("package_name"),
                    appName = obj.getString("app_name"),
                    title = obj.getString("title"),
                    text = obj.getString("text"),
                    shortText = obj.optString("short_text", ""),
                    progress = if (obj.has("progress")) obj.getDouble("progress") else null,
                    timerAt = obj.optLong("timer_at", 0L),
                    countsDown = obj.optBoolean("counts_down", false),
                    appIcon = obj.optString("app_icon", ""),
                )
                "live_update_ended" -> LiveUpdateEnded(key = obj.getString("notification_key"))
                "call_incoming" -> CallIncoming(
                    callId = obj.getString("call_id"),
                    caller = obj.optString("caller", ""),
                    canAnswer = obj.optBoolean("can_answer", false),
                    canDecline = obj.optBoolean("can_decline", false)
                )
                "call_active" -> CallActive(callId = obj.getString("call_id"))
                "call_ended" -> CallEnded(callId = obj.getString("call_id"))
                "capture_request" -> CaptureRequest(
                    requestId = obj.getString("request_id"),
                    scan = obj.optString("mode", "scan") != "photo"
                )
                "clipboard_request" -> ClipboardRequest(requestId = obj.getString("request_id"))
                "clipboard_response" -> ClipboardResponse(
                    requestId = obj.getString("request_id"),
                    status = obj.getString("status"),
                    text = if (obj.has("text")) obj.getString("text") else null,
                    sensitive = obj.optBoolean("sensitive", false)
                )
                "capture_cancelled" -> CaptureCancelled(requestId = obj.getString("request_id"))
                "call_action" -> CallAction(
                    callId = obj.getString("call_id"),
                    answer = obj.getString("action") == "answer",
                    moveHeadphones = obj.optBoolean("move_headphones", false)
                )
                "notification_reply" -> NotificationReply(
                    notificationKey = obj.getString("notification_key"),
                    text = obj.getString("text")
                )
                "mac_files_list_request" -> MacFilesListRequest(
                    path = obj.getString("path"), page = obj.optInt("page", 0),
                    pageSize = obj.optInt("page_size", 200), sortBy = obj.optString("sort_by", "name"),
                    sortDir = obj.optString("sort_dir", "asc"),
                    foldersFirst = obj.optBoolean("folders_first", true), query = obj.optString("query", "")
                )
                "mac_files_list_response" -> {
                    val arr = obj.getJSONArray("entries")
                    val entries = (0 until arr.length()).map { i ->
                        val e = arr.getJSONObject(i)
                        FileEntry(e.getString("name"), e.getString("relative_path"),
                            e.getBoolean("is_directory"), e.getLong("size"),
                            e.getLong("modified"), e.getString("mime_type"))
                    }
                    MacFilesListResponse(obj.getString("path"), entries,
                        obj.getInt("total_count"), obj.getInt("page"), obj.getBoolean("needs_permission"))
                }
                "mac_file_thumbnail_request" -> MacFileThumbnailRequest(obj.getString("path"))
                "mac_file_thumbnail_response" -> MacFileThumbnailResponse(obj.getString("path"), obj.getString("data"))
                "mac_folder_stats_request" -> MacFolderStatsRequest(obj.getString("path"))
                "mac_folder_stats_response" -> MacFolderStatsResponse(
                    obj.getString("path"), obj.getInt("dir_count"), obj.getInt("file_count"), obj.getLong("total_size"))
                "mac_file_download_request" -> MacFileDownloadRequest(obj.getString("transfer_id"), obj.getString("path"))
                "mac_file_download_ready" -> MacFileDownloadReady(
                    obj.getString("transfer_id"), obj.getString("filename"),
                    obj.getString("mime_type"), obj.getLong("file_size"))
                else -> throw IllegalArgumentException("Unknown message type: $type")
            }
        }
    }
}
