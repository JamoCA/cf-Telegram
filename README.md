# Telegram.cfc

A single ColdFusion component that sends messages through the [Telegram Bot API](https://core.telegram.org/bots/api). I wrote it to get notifications on my phone from server-side code, and could not find a current CFML library that did it.

It has no dependencies. Copy `Telegram.cfc` into your application and use it.

## Requirements

- Adobe ColdFusion 2016 or later, or Lucee 5 or later
- A Telegram bot token (free, takes about a minute to get)

The tests pass on Adobe ColdFusion 2016.0.17, 2023.0.26, and 2025.0.14, and on Lucee 5.4.8 and 6.2.9.

## Getting a bot token and your chat ID

1. In Telegram, open a chat with `@BotFather`, send `/newbot`, and follow the prompts. It gives you a token that looks like `123456789:AAH...`.
2. Open a chat with your new bot and send it any message. A bot cannot message you until you have written to it first.
3. Call `findChats()`, or use the "Find my chat ID" button on the demo page. Your chat ID is the `id` of the chat it lists.

The chat ID is a number. Your own `@username` does not work as a chat ID; Telegram accepts an `@name` only for public channels and groups.

`findChats()` may not work right away. With a brand new bot, it can take a while after you send your first message before Telegram hands that message to the bot. Until then the call succeeds but lists no chats. Wait a bit and try again.

If you do not want to wait, there is another way to get the number: message `@userinfobot` in Telegram. It replies with your numeric user ID, which is also the chat ID of your one-to-one chat with any bot. It is a third-party bot, and it only works for your own chat, not for a group or channel.

To post to a group or channel, add the bot to it (as an administrator, for a channel), post something there, and run `findChats()` again. Group and channel IDs are negative numbers.

## Usage

```cfc
initArgs = [
	"botToken": "123456789:AAH...",
	"defaultChatId": "987654321"
];
telegram = new Telegram( argumentCollection=initArgs );

result = telegram.sendMessage( text="Nightly import finished: 4,210 rows" );

if ( !result.ok ) {
	writeLog( text="Telegram: " & result.description, type="error" );
}
```

Keep the token out of source control. Anyone who has it can send messages as your bot and read what people send to it.

### sendMessage()

| Argument | Default | Notes |
|---|---|---|
| `text` | required | Longer than 4,096 characters is fine. See "Long messages." |
| `chatId` | `defaultChatId` | A numeric ID or `@channelusername`. |
| `parseMode` | `""` | `HTML`, `MarkdownV2`, or `Markdown`. Blank sends plain text. |
| `silent` | `false` | Delivers without a notification sound. |
| `disablePreview` | `false` | Turns off the link preview. |
| `options` | `{}` | Any other [sendMessage parameter](https://core.telegram.org/bots/api#sendmessage), such as `message_thread_id` or `reply_markup`. Struct and array values are sent as JSON. |

It returns a struct:

| Key | Meaning |
|---|---|
| `ok` | `true` when every part was delivered. |
| `statusCode` | HTTP status of the last request. `0` means Telegram could not be reached. |
| `errorCode` | Telegram's error code, or `0`. |
| `description` | Telegram's error text, or a message from the component. |
| `retryAfter` | Seconds to wait, when Telegram rate-limits the bot (error 429). |
| `parts` | How many messages the text needed. |
| `sent` | How many were delivered. |
| `messageIds` | The ID of each delivered message, as strings. |
| `responses` | The full result of each request. |

`sendMessage()` does not throw when Telegram rejects the request or the network is down. A notification that fails should not take your page down with it, so check `ok`. The only exception thrown is `Telegram.MissingToken`, from `init()`, when the token is blank.

### Formatting

With `parseMode="HTML"` Telegram accepts a small set of tags (`<b>`, `<i>`, `<u>`, `<s>`, `<code>`, `<pre>`, `<a href>`, and a few more). Any text you did not write yourself has to be escaped, or a stray `<` gets the whole message rejected:

```cfc
telegram.sendMessage(
	text = "<b>Order failed</b>" & chr( 10 ) & telegram.escapeHtml( errorMessage ),
	parseMode = "HTML"
);
```

Use `escapeHtml()` for this, not `encodeForHTML()`. Telegram supports only four named entities (`&lt;`, `&gt;`, `&amp;`, and `&quot;`), and `encodeForHTML()` emits others, such as `&eacute;` and `&mdash;`.

`escapeMarkdownV2()` does the same job for `MarkdownV2`, which has 18 reserved characters. HTML is the easier of the two to get right.

### Long messages

Telegram caps a message at 4,096 characters. `sendMessage()` splits longer text into several messages, breaking at a line break when it can, otherwise at a space, and mid-word only as a last resort. If one part fails, it stops and reports how many were sent.

The splitter does not understand HTML or Markdown. A formatted message over the limit can be cut inside a tag, and Telegram will reject that part. Keep formatted messages short, or split them yourself.

### Sending files

```cfc
// any file, up to 50 MB
result = telegram.sendDocument(
	file = "D:\reports\nightly-2026-11-20.pdf",
	caption = "Nightly report",
	fileName = "nightly-report.pdf"
);

// an image, shown inline (up to 10 MB)
telegram.sendPhoto( file = "D:\charts\traffic.png", caption = "Today's traffic" );
```

| Argument | Default | Notes |
|---|---|---|
| `file` | required | The absolute path of a local file, or an `http(s)` URL that Telegram downloads itself. |
| `caption` | `""` | Text shown with the file, up to 1,024 characters. |
| `chatId` | `defaultChatId` | |
| `fileName` | the file's own name | The name the recipient sees. |
| `parseMode` | `""` | Formatting of the caption. |
| `silent` | `false` | |
| `options` | `{}` | Any other parameter of the method. |

Both return the same struct as `apiCall()` (`ok`, `statusCode`, `errorCode`, `description`, `retryAfter`, `result`) plus `messageId`. Like `sendMessage()`, they do not throw. A caption is not split: one over 1,024 characters is rejected by Telegram.

`sendPhoto()` lets Telegram compress the image. Use `sendDocument()` when the recipient needs the original file.

#### Sending by URL

If the file is already on the public web, pass its address and Telegram downloads it itself. Nothing is uploaded from your server:

```cfc
telegram.sendPhoto( file = "https://www.example.com/charts/today.png", caption = "Today's traffic" );
```

Telegram has to be able to reach the address, so an intranet host or a page behind a login will not work. A photo sent this way can be at most 5 MB. `sendDocument()` accepts a URL too, but Telegram only takes GIF, PDF, and ZIP files that way, up to 20 MB.

For the other one-file methods, `apiUpload()` does the same job with the method and parameter named explicitly:

```cfc
telegram.apiUpload( "sendVideo", "video", "D:\clips\demo.mp4", [ "chat_id": "987654321" ] );
```

#### What happens to the file

A local file is copied into a randomly named directory under the temp directory, uploaded from there, and the copy is deleted, whether or not the upload worked. Your original is not touched.

The copy is there because of a `cfhttp` quirk. Adobe ColdFusion 2016 and 2018 send the full local path as the multipart file name, not just the name. Telegram shows the recipient only the bare name either way, but the full string still reaches Telegram's servers. With the staged copy, what reaches them on those versions is the temp path (`...\Temp\tgcfc-3f9a...\nightly-report.pdf`) and not where the file lives in your application. Newer Adobe versions and Lucee send only the name.

Pass `tempDirectory` to `init()` if you want the staging to happen somewhere other than the engine's temp directory.

### Other methods

- `getMe()` checks that the token works and returns the bot's name and username.
- `findChats()` lists the chats that wrote to the bot in the last day or so. It does not work while the bot has a webhook set.
- `apiCall( apiMethod, params )` calls any Bot API method by name, for everything else:

```cfc
telegram.apiCall( "sendChatAction", [ "chat_id": "987654321", "action": "typing" ] );
```

- `splitText( text, limit )` and `formatId( value )` are the helpers the methods above use. `formatId()` returns an ID as a plain string of digits. Chat IDs such as `-1001234567890` do not fit in 32 bits, and this keeps one from ever being printed in scientific notation.

### init() arguments

| Argument | Default | Notes |
|---|---|---|
| `botToken` | required | |
| `defaultChatId` | `""` | Used when `sendMessage()` gets no `chatId`. |
| `timeout` | `15` | Seconds to wait for Telegram. |
| `apiBaseUrl` | `https://api.telegram.org` | Change it only if you run your own Bot API server. |
| `uploadTimeout` | `120` | Seconds to wait when a request uploads a file. |
| `tempDirectory` | the engine's temp directory | Where files are staged for upload. |

## Demo page

The repository includes a form for trying the component on a local [CommandBox](https://www.ortussolutions.com/products/commandbox) server:

```
box server start
```

Then open http://localhost:8817/demo.cfm. Enter a token and a chat ID, then send any mix of a message, an uploaded image, an image URL, and an uploaded file with one button. The page shows the struct that came back from each call. An upload is received into a temp directory, sent, and deleted. The message becomes the caption of the first image or file when it is 1,024 characters or less; longer text goes out first as its own message.

If you would rather not paste the token each time, set `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID` as environment variables before starting the server. The page falls back to them when the fields are blank and never prints them.

The demo answers only requests from the local machine or a private network address. It is not meant to be deployed. On a real site you need only `Telegram.cfc`.

## Tests

Open http://localhost:8817/tests/index.cfm. The tests use a stub in place of the HTTP call, so they need no token and send nothing to Telegram. The page returns plain text, with HTTP 500 if any check fails.

### Live tests

`tests/live.cfm` runs the component against the real Bot API. It needs a bot token and a chat ID, sends about 20 messages to that chat (text, formatting, a split long message, a button, documents, photos, a location, an edit, a delete, and three requests that are meant to fail), and shows a pass or fail for each along with what you should see in the chat. Like the demo, it only answers local addresses.

## Example endpoint

`taffy/telegramAPI.cfc` is an example [Taffy](https://taffy.io/) resource that puts the component behind an HTTP endpoint, so a script or another machine can send a notification without holding the bot token. It accepts a form post with a `key`, a `message`, and optionally `imageUrl`, `image` (upload), `file` (upload), `parseMode`, and `silent`.

It is a starting point, not something to deploy as it is. Replace the placeholder key, token, and chat ID, and load the real values from somewhere outside the web root and outside source control.

## Limitations

- Text, documents, and photos have their own methods. Everything else goes through `apiCall()` or `apiUpload()`. Methods that take several files at once, such as `sendMediaGroup`, are not supported.
- No automatic retry. When Telegram answers 429, `retryAfter` tells you how long to wait and the rest is up to you.
- Sending only. There is no webhook or update handling beyond `findChats()`.
