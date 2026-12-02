# Flutter chatroom replies

Implemented 2026-12-02. Backend migration `drizzle/local/0129_brainy_talos.sql` is applied to local only. Deploy/migrate the backend for dev/stg before releasing this Flutter build there. The seller-web API handoff is separate in the backend repository.

## User flow

Long-press a saved text message or attachment and select 回覆. 複製 remains available for text. The composer shows a cancellable quote; selection/cancellation preserves typed content and chosen files. Reply messages show a bounded original-message preview, including attachment-only labels. Replying to a reply adds just one quote level.

Tapping a visible original scrolls to and briefly highlights it. A distant original opens a separately loaded historical context view containing at most 20 messages on the first request. Load nearby older/newer pages explicitly; 回到最新訊息 restores the live timeline. The composer remains mounted through context navigation. Live SSE still merges into the normal history while the context view is open, without marking incoming messages read just because the chat route remains on screen.

Both sync and legacy chat pages show replies. Legacy sends retain their existing non-idempotent behavior. Sync drafts freeze reply targets and clientMessageId through failures/retries and handle REST/SSE confirmation in either order. Missing originals remain failed replies, never silently converted to ordinary messages. Their text remains available to copy and compose a new reply.

## App APIs

- `POST /api/chatroom/sync/message/:chatRoomId`: optional `replyToMessageId` UUID/null. Send the selected target ID only; quote text/sender are server-generated. Existing senderType=user, content, attachments, clientMessageId remain. Text may be null for attachment-only sends.
- `POST /api/chatroom/message/:chatRoomId`: legacy equivalent, without acquiring sync retry semantics.
- `GET /api/chatroom/sync/history/:chatRoomId/around/:messageId?limit=20`: bounded original context. Backend accepts limit 1–50. Returns targetMessageId, messages (newest-first), olderCursor, newerCursor, hasMoreOlder, hasMoreNewer.
- `GET /api/chatroom/sync/history/:chatRoomId?before=...` or `?after=...`: nearest older/newer page, returned newest-first. Cursor parameters exclude the boundary and cannot be combined with each other or page/date filters.

Send/history/lastMessage/message.created payloads add nullable `replyToMessageId` and `replyTo`:

```json
{
  "replyToMessageId": "<original-message-UUID>",
  "replyTo": {
    "id": "<original-message-UUID>",
    "senderType": "seller",
    "contentPreview": "原文摘要\n第二行",
    "attachmentCount": 0,
    "attachmentKind": null,
    "available": true
  }
}
```

Old payloads without these fields parse as ordinary messages. Reply actions are enabled only for saved messages whose payload includes replyToMessageId (including null), so older backends do not silently ignore a new reply selection. Copy remains available. Existing read patches retain the stored quote. Content previews contain at most 200 Unicode code points. Actual newlines in content remain untouched.

`404 CHAT_REPLY_TARGET_UNAVAILABLE` means the original is missing or belongs to another room. The sync draft retains its target/text and displays an actionable error; automatic retry is disabled. `409 CLIENT_MESSAGE_ID_CONFLICT` means a retry ID was reused with changed content, attachments, or reply target.

## Changed areas

- `ChatMessage` / `ChatReply` parsing and serialization.
- `ChatDraft` target snapshot, send payload and retry behavior.
- Shared `ChatMessageWidget`, `ChatQuoteWidget`, and `ChatInputWidget`.
- `ChatReplyHistoryView`: bounded context, cancellable requests, paging, highlighting.
- `SyncChatroomPage` / `LegacyChatroomPage` integration.
- Reply model, retry, menu/composer and historical-navigation regression tests.
