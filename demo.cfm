<cfsetting showdebugoutput="false">
<!---
	Demo page for Telegram.cfc. Meant for a local CommandBox server.
	It only answers requests from this machine or a private network address,
	because anyone who can reach it can send messages as your bot when the
	TELEGRAM_BOT_TOKEN environment variable is set. Do not deploy this folder.
--->
<cfscript>
function demoEnv( required string name ) {
	var value = createObject( "java", "java.lang.System" ).getenv( javacast( "string", arguments.name ) );
	return isNull( value ) ? "" : trim( value );
}

function demoRemoveDirectory( required string directory ) {
	try {
		if ( directoryExists( arguments.directory ) ) {
			directoryDelete( arguments.directory, true );
		}
	} catch ( any ignored ) {}
}

// Receives one browser upload into the given directory. A file field left empty is not an error.
function demoReceiveUpload( required string directory, required string fieldName ) {
	var info = [ "received": false, "path": "", "name": "", "error": "" ];
	var uploaded = "";
	if ( !structKeyExists( form, arguments.fieldName ) || !len( form[ arguments.fieldName ] ) ) {
		return info;
	}
	try {
		uploaded = fileUpload( arguments.directory, arguments.fieldName, "", "makeunique" );
		if ( !len( uploaded.clientFile ) ) {
			return info;
		}
		if ( val( uploaded.fileSize ) eq 0 ) {
			info.error = uploaded.clientFile & " is empty.";
			return info;
		}
		info.received = true;
		info.path = uploaded.serverDirectory & "/" & uploaded.serverFile;
		info.name = uploaded.clientFile;
	} catch ( any e ) {
		info.error = e.message;
	}
	return info;
}

function demoIsPrivateAddress( required string ip ) {
	return createObject( "java", "java.util.regex.Pattern" )
		.compile( "^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|::1$|0:0:0:0:0:0:0:1$)" )
		.matcher( javacast( "string", arguments.ip ) )
		.find();
}
</cfscript>

<cfif !demoIsPrivateAddress( cgi.remote_addr )>
	<cfheader statuscode="403">
	<cfcontent type="text/plain; charset=utf-8" reset="true"><cfoutput>The Telegram.cfc demo only runs from a local or private network address.</cfoutput><cfabort>
</cfif>

<cfparam name="form.action" default="">
<cfparam name="form.botToken" default="">
<cfparam name="form.chatId" default="">
<cfparam name="form.text" default="Hello from Telegram.cfc">
<cfparam name="form.parseMode" default="">
<cfparam name="form.silent" default="0">
<cfparam name="form.photoUrl" default="">
<cfparam name="form.disablePreview" default="0">
<cfparam name="url.apiBaseUrl" default="">

<cfscript>
envToken = demoEnv( "TELEGRAM_BOT_TOKEN" );
envChatId = demoEnv( "TELEGRAM_CHAT_ID" );
botToken = len( trim( form.botToken ) ) ? trim( form.botToken ) : envToken;
chatId = len( trim( form.chatId ) ) ? trim( form.chatId ) : envChatId;

// One entry per call made: [ "title": "sendMessage()", "result": struct ]
results = [];
errorMessage = "";
uploadNotice = "";

if ( cgi.request_method eq "POST" && len( form.action ) ) {
	if ( !len( botToken ) ) {
		errorMessage = "Enter a bot token, or set the TELEGRAM_BOT_TOKEN environment variable and restart the server.";
	} else {
		initArgs = [
			"botToken": botToken,
			"defaultChatId": chatId
		];
		// Dry runs: ?apiBaseUrl=http://127.0.0.1:port sends to a stand-in server on this
		// machine. Loopback only, so a crafted link cannot send the token to another host.
		if ( reFind( "^http://(127\.0\.0\.1|localhost):\d+$", trim( url.apiBaseUrl ) ) ) {
			initArgs[ "apiBaseUrl" ] = trim( url.apiBaseUrl );
		}
		telegram = new Telegram( argumentCollection=initArgs );

		switch ( form.action ) {
			case "send":
				// Any mix of text, an uploaded image, an image URL, and an uploaded file.
				// Uploads land in their own temp directory, which is deleted once the sends are done.
				photoUrl = trim( form.photoUrl );
				if ( len( photoUrl ) && !reFindNoCase( "^https?://", photoUrl ) ) {
					errorMessage = "The image URL has to start with http:// or https://.";
					break;
				}
				uploadDir = getTempDirectory() & "tgcfc-demo-" & lCase( replace( createUUID(), "-", "", "all" ) );
				directoryCreate( uploadDir );
				try {
					imageUpload = demoReceiveUpload( uploadDir, "image" );
					fileAttachment = demoReceiveUpload( uploadDir, "attachment" );
					sendQueue = [];
					if ( imageUpload.received ) {
						arrayAppend( sendQueue, [ "method": "sendPhoto", "file": imageUpload.path, "fileName": imageUpload.name ] );
					}
					if ( len( photoUrl ) ) {
						// No upload: Telegram downloads the image from this address itself.
						arrayAppend( sendQueue, [ "method": "sendPhoto", "file": photoUrl, "fileName": "" ] );
					}
					if ( fileAttachment.received ) {
						arrayAppend( sendQueue, [ "method": "sendDocument", "file": fileAttachment.path, "fileName": fileAttachment.name ] );
					}

					if ( len( imageUpload.error ) ) {
						errorMessage = "The image could not be received: " & imageUpload.error;
					} else if ( len( fileAttachment.error ) ) {
						errorMessage = "The file could not be received: " & fileAttachment.error;
					} else if ( !arrayLen( sendQueue ) && !len( trim( form.text ) ) ) {
						errorMessage = "Enter a message, an image URL, or choose an image or a file to send.";
					} else {
						// Text rides along as the caption of the first item when it fits (1,024 characters).
						// Otherwise, or when there is nothing to attach it to, it goes out as its own message first.
						captionPending = ( len( trim( form.text ) ) gt 0 );
						sendFailed = false;
						if ( captionPending && ( !arrayLen( sendQueue ) || len( form.text ) gt 1024 ) ) {
							sendArgs = [
								"text": form.text,
								"parseMode": form.parseMode,
								"silent": ( form.silent eq 1 ),
								"disablePreview": ( form.disablePreview eq 1 )
							];
							sendResult = telegram.sendMessage( argumentCollection=sendArgs );
							arrayAppend( results, [ "title": "sendMessage()", "result": sendResult ] );
							sendFailed = !sendResult.ok;
							captionPending = false;
						}
						for ( queued in sendQueue ) {
							if ( sendFailed ) {
								break;
							}
							mediaArgs = [
								"file": queued.file,
								"fileName": queued.fileName,
								"caption": captionPending ? form.text : "",
								"parseMode": captionPending ? form.parseMode : "",
								"silent": ( form.silent eq 1 )
							];
							captionPending = false;
							if ( queued.method eq "sendPhoto" ) {
								sendResult = telegram.sendPhoto( argumentCollection=mediaArgs );
							} else {
								sendResult = telegram.sendDocument( argumentCollection=mediaArgs );
							}
							arrayAppend( results, [ "title": queued.method & "()", "result": sendResult ] );
							sendFailed = !sendResult.ok;
						}
						if ( sendFailed && queued.file neq sendQueue[ arrayLen( sendQueue ) ].file ) {
							errorMessage = "Stopped at the first failure. Anything after it was not sent.";
						}
					}
				} catch ( any e ) {
					errorMessage = "Sending failed: " & e.message;
				}
				hadUploads = ( arrayLen( directoryList( uploadDir, false, "name" ) ) gt 0 );
				demoRemoveDirectory( uploadDir );
				if ( hadUploads ) {
					uploadNotice = directoryExists( uploadDir )
						? "The uploaded files could not be deleted from " & uploadDir
						: "The uploaded files were deleted from the server's temp directory.";
				}
				break;
			case "getMe":
				arrayAppend( results, [ "title": "getMe()", "result": telegram.getMe() ] );
				break;
			case "findChats":
				arrayAppend( results, [ "title": "findChats()", "result": telegram.findChats() ] );
				break;
			case "diagnose":
				// Everything Telegram will say about why no chat shows up.
				me = telegram.getMe();
				hook = telegram.apiCall( "getWebhookInfo" );
				updates = telegram.apiCall( "getUpdates", [ "limit": "100" ] );
				kinds = [];
				shapes = [];
				foundChats = [];
				if ( isArray( updates.result ) ) {
					foundChats = telegram.chatsFromUpdates( updates.result );
					for ( update in updates.result ) {
						if ( isStruct( update ) ) {
							arrayAppend( kinds, listSort( lCase( structKeyList( update ) ), "text" ) );
							// Key names only, no message content, to show the shape of each update.
							for ( updateKey in update ) {
								if ( isStruct( update[ updateKey ] ) ) {
									shape = updateKey & " = " & listSort( lCase( structKeyList( update[ updateKey ] ) ), "text" );
									if ( structKeyExists( update[ updateKey ], "chat" ) ) {
										shape = shape & " | chat is " & ( isStruct( update[ updateKey ].chat ) ? "a struct with " & listSort( lCase( structKeyList( update[ updateKey ].chat ) ), "text" ) : "not a struct" );
									}
									arrayAppend( shapes, shape );
								}
							}
						}
					}
				}
				diagnosis = [
					"ok": ( me.ok && hook.ok && updates.ok ),
					"description": len( me.description ) ? me.description : ( len( hook.description ) ? hook.description : updates.description ),
					"botUsername": ( me.ok && isStruct( me.result ) && structKeyExists( me.result, "username" ) ) ? "@" & me.result.username : "",
					"botName": ( me.ok && isStruct( me.result ) && structKeyExists( me.result, "first_name" ) ) ? me.result.first_name : "",
					"webhookUrl": ( hook.ok && isStruct( hook.result ) && structKeyExists( hook.result, "url" ) ) ? hook.result.url : "",
					"pendingUpdateCount": ( hook.ok && isStruct( hook.result ) && structKeyExists( hook.result, "pending_update_count" ) ) ? javacast( "int", val( hook.result.pending_update_count ) ) : "",
					"updatesReturned": isArray( updates.result ) ? javacast( "int", arrayLen( updates.result ) ) : "",
					"updateKinds": kinds,
					"updateShapes": shapes,
					"chats": foundChats,
					"getUpdatesStatus": updates.statusCode,
					"getUpdatesError": updates.ok ? "" : updates.description
				];
				arrayAppend( results, [ "title": "Diagnostics", "result": diagnosis ] );
				break;
			default:
				errorMessage = "Unknown action.";
		}
	}
}
</cfscript>

<cfcontent type="text/html; charset=utf-8" reset="true"><!DOCTYPE html>
<html lang="en">
<head>
	<meta charset="utf-8">
	<meta name="viewport" content="width=device-width, initial-scale=1">
	<meta name="robots" content="noindex, nofollow">
	<title>Telegram.cfc demo</title>
	<style>
		body { font-family: system-ui, "Segoe UI", Arial, sans-serif; line-height: 1.45; color: #1c2430; background: #f4f6f9; margin: 0; }
		main { max-width: 760px; margin: 0 auto; padding: 24px 16px 48px; }
		h1 { font-size: 1.5rem; margin: 0 0 4px; }
		h2 { font-size: 1.1rem; margin: 28px 0 8px; }
		p.lead { margin: 0 0 20px; color: #4a5565; }
		form { background: #fff; border: 1px solid #d5dbe4; border-radius: 8px; padding: 20px; }
		label { display: block; font-weight: 600; margin: 14px 0 4px; }
		label.inline { display: inline-block; font-weight: 400; margin: 12px 18px 0 0; }
		.hint { font-weight: 400; color: #5b6676; font-size: 0.875rem; }
		input[type=text], input[type=password], select, textarea { width: 100%; box-sizing: border-box; padding: 8px 10px; border: 1px solid #b6bfcc; border-radius: 6px; font: inherit; background: #fff; color: inherit; }
		textarea { min-height: 130px; resize: vertical; }
		.buttons { margin-top: 20px; display: flex; flex-wrap: wrap; gap: 10px; }
		button { font: inherit; padding: 9px 16px; border-radius: 6px; border: 1px solid #1f6feb; background: #1f6feb; color: #fff; cursor: pointer; }
		button.secondary { background: #fff; color: #1f6feb; }
		button:focus-visible, input:focus-visible, select:focus-visible, textarea:focus-visible { outline: 3px solid #f0a000; outline-offset: 1px; }
		.notice { border-radius: 6px; padding: 10px 14px; margin: 16px 0; }
		.notice.error { background: #fde8e8; border: 1px solid #e5a3a3; }
		.notice.success { background: #e5f6ea; border: 1px solid #9fd3ae; }
		.result { overflow-x: auto; }
		ol { padding-left: 20px; }
		code { background: #e8ecf2; padding: 1px 5px; border-radius: 4px; }
	</style>
</head>
<body>
<main>
<cfoutput>
	<h1>Telegram.cfc demo</h1>
	<p class="lead">Send a Telegram message from ColdFusion and see exactly what the component returns.</p>

	<cfif len( errorMessage )>
		<div class="notice error" role="alert">#encodeForHTML( errorMessage )#</div>
	</cfif>

	<cfloop array="#results#" index="entry">
		<cfset result = entry.result>
		<cfset resultTitle = entry.title>
		<cfif structKeyExists( result, "chats" ) && arrayLen( result.chats )>
			<div class="notice success" role="status">
				<cfloop array="#result.chats#" index="foundChat">
					<div>Chat ID: <strong><code>#encodeForHTML( foundChat.id )#</code></strong>
						- #encodeForHTML( foundChat.name )#
						<cfif len( foundChat.username )>(@#encodeForHTML( foundChat.username )#)</cfif>
						#encodeForHTML( foundChat.type )#</div>
				</cfloop>
				Copy the number into the Chat ID field.
			</div>
		</cfif>
		<cfif result.ok && form.action eq "findChats" && !arrayLen( result.chats )>
			<div class="notice error" role="alert">
				The token works, but Telegram has no recent messages for this bot, so there is no chat to list.
				In Telegram, open the chat with your bot, press Start (or send any message), then choose "Find my chat ID" again.
				If you already did that, wait a bit and try again. With a new bot it can take a while before the first message shows up here.
				To skip the wait, message <code>@userinfobot</code> in Telegram and use the number it replies with as your chat ID.
			</div>
		<cfelseif result.ok>
			<div class="notice success" role="status">#encodeForHTML( resultTitle )# succeeded.</div>
		<cfelse>
			<div class="notice error" role="alert">#encodeForHTML( resultTitle )# failed: #encodeForHTML( result.description )#
				<cfif result.description contains "can't parse entities">
					<br>This is about the message text, not the attached file. With Formatting set to
					#encodeForHTML( len( form.parseMode ) ? form.parseMode : "a format" )#, Telegram reads the message as markup and rejected a character in it.
					Set Formatting to "Plain text," or escape the text (<code>escapeMarkdownV2()</code> or <code>escapeHtml()</code> in your own code).
				</cfif>
			</div>
		</cfif>
	</cfloop>

	<cfif len( uploadNotice )>
		<div class="notice success" role="status">#encodeForHTML( uploadNotice )#</div>
	</cfif>

	<form method="post" action="demo.cfm" enctype="multipart/form-data" autocomplete="off">
		<label for="botToken">Bot token
			<span class="hint">
				<cfif len( envToken )>
					- leave blank to use the TELEGRAM_BOT_TOKEN environment variable
				<cfelse>
					- from @BotFather
				</cfif>
			</span>
		</label>
		<input type="password" id="botToken" name="botToken" value="#encodeForHTML( form.botToken )#" autocomplete="off" spellcheck="false">

		<label for="chatId">Chat ID
			<span class="hint">
				<cfif len( envChatId )>
					- leave blank to use the TELEGRAM_CHAT_ID environment variable
				<cfelse>
					- a number. Your own @username does not work here (only a public channel's does). Use "Find my chat ID" to get the number.
				</cfif>
			</span>
		</label>
		<input type="text" id="chatId" name="chatId" value="#encodeForHTML( form.chatId )#" spellcheck="false">

		<label for="text">Message <span class="hint">- optional when you send an image or a file. With one, it becomes the caption of the first item if it is 1,024 characters or less; longer text is sent first as its own message.</span></label>
		<textarea id="text" name="text">#encodeForHTML( form.text )#</textarea>

		<label for="parseMode">Formatting <span class="hint">- how Telegram reads the message or caption text above. It has nothing to do with the type of file you attach. Leave it on plain text unless the message itself is written in that format.</span></label>
		<select id="parseMode" name="parseMode">
			<option value="" <cfif !len( form.parseMode )>selected</cfif>>Plain text</option>
			<option value="HTML" <cfif form.parseMode eq "HTML">selected</cfif>>HTML</option>
			<option value="MarkdownV2" <cfif form.parseMode eq "MarkdownV2">selected</cfif>>MarkdownV2</option>
			<option value="Markdown" <cfif form.parseMode eq "Markdown">selected</cfif>>Markdown (legacy)</option>
		</select>

		<label for="image">Image <span class="hint">- optional. Uploaded here, sent as a photo (10 MB or less), then deleted from this server.</span></label>
		<input type="file" id="image" name="image" accept="image/*">

		<label for="photoUrl">Image URL <span class="hint">- optional. Telegram downloads a public image (5 MB or less) from this address itself. Nothing is uploaded from this server.</span></label>
		<input type="text" id="photoUrl" name="photoUrl" value="#encodeForHTML( form.photoUrl )#" placeholder="https://www.example.com/image.png" spellcheck="false">

		<label for="attachment">File <span class="hint">- optional. Uploaded here, sent as a document (50 MB or less), then deleted from this server.</span></label>
		<input type="file" id="attachment" name="attachment">

		<label class="inline"><input type="checkbox" name="silent" value="1" <cfif form.silent eq 1>checked</cfif>> Send silently</label>
		<label class="inline"><input type="checkbox" name="disablePreview" value="1" <cfif form.disablePreview eq 1>checked</cfif>> No link preview</label>

		<div class="buttons">
			<button type="submit" name="action" value="send">Send</button>
			<button type="submit" name="action" value="getMe" class="secondary">Test bot token</button>
			<button type="submit" name="action" value="findChats" class="secondary">Find my chat ID</button>
			<button type="submit" name="action" value="diagnose" class="secondary">Diagnose</button>
		</div>
	</form>

	<cfloop array="#results#" index="entry">
		<h2>Returned by #encodeForHTML( entry.title )#</h2>
		<div class="result"><cfdump var="#entry.result#"></div>
	</cfloop>

	<h2>First time?</h2>
	<ol>
		<li>In Telegram, open a chat with <code>@BotFather</code>, send <code>/newbot</code>, and copy the token it gives you.</li>
		<li>Open a chat with your new bot and send it any message. A bot cannot message you until you have written to it first.</li>
		<li>Paste the token above and choose "Find my chat ID." Your chat ID appears in a green box. With a new bot this may not work right away: it can take a while before Telegram hands your first message to the bot, so if no chat is listed, wait a bit and try again.</li>
		<li>Another way to get your chat ID: message <code>@userinfobot</code> in Telegram. It replies with your numeric user ID, which is also the chat ID for your one-to-one chat with the bot.</li>
		<li>Paste that ID into the Chat ID field and send a message.</li>
	</ol>
</cfoutput>
</main>
</body>
</html>
