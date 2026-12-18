/**
 * Telegram.cfc
 *
 * Sends messages and files through the Telegram Bot API (https://core.telegram.org/bots/api).
 * Works on Adobe ColdFusion 2016+ and Lucee 5+. No dependencies.
 *
 * Usage:
 *     initArgs = [ "botToken": "123456:ABC...", "defaultChatId": "123456789" ];
 *     telegram = new Telegram( argumentCollection=initArgs );
 *     result = telegram.sendMessage( text="Build finished" );
 *     if ( !result.ok ) { writeLog( text=result.description, type="error" ); }
 *
 * Nothing here throws when Telegram rejects a request or cannot be reached.
 * Check the "ok" key of the returned struct instead. The bot token is never
 * included in a returned error message.
 */
component displayname="Telegram" output="false" {

	variables.botToken = "";
	variables.defaultChatId = "";
	variables.timeout = 15;
	variables.uploadTimeout = 120;
	variables.tempDirectory = "";
	variables.apiBaseUrl = "https://api.telegram.org";

	// Telegram's limit for the text of one message, in UTF-16 code units.
	variables.MAX_TEXT_LENGTH = 4096;
	variables.PARSE_MODES = "HTML,MarkdownV2,Markdown";

	/**
	 * @botToken      The token @BotFather gave you, like 123456:ABC-DEF...
	 * @defaultChatId Chat to send to when sendMessage() is called without a chatId.
	 * @timeout       Seconds to wait for Telegram before giving up.
	 * @apiBaseUrl    Override only when you run your own Bot API server.
	 * @uploadTimeout Seconds to wait when a request uploads a file.
	 * @tempDirectory Where files are staged for upload. Defaults to the
	 *                engine's temp directory.
	 */
	public any function init(
		required string botToken,
		string defaultChatId="",
		numeric timeout=15,
		string apiBaseUrl="https://api.telegram.org",
		numeric uploadTimeout=120,
		string tempDirectory=""
	) {
		variables.uploadTimeout = javacast( "int", max( 1, int( val( arguments.uploadTimeout ) ) ) );
		variables.tempDirectory = len( trim( arguments.tempDirectory ) ) ? trim( arguments.tempDirectory ) : getTempDirectory();
		if ( !javaFind( variables.tempDirectory, "[\\/]$" ) ) {
			variables.tempDirectory = variables.tempDirectory & "/";
		}
		variables.botToken = trim( arguments.botToken );
		if ( !len( variables.botToken ) ) {
			throw( type="Telegram.MissingToken", message="A Telegram bot token is required." );
		}
		variables.defaultChatId = trim( arguments.defaultChatId );
		variables.timeout = javacast( "int", max( 1, int( val( arguments.timeout ) ) ) );
		variables.apiBaseUrl = javaReplace( trim( arguments.apiBaseUrl ), "/+$", "" );
		return this;
	}

	/**
	 * Sends a text message. Text longer than 4,096 characters is split into
	 * several messages, breaking at a line break or a space where possible.
	 *
	 * @text           The message. Required.
	 * @chatId         Numeric chat ID or @channelusername. Falls back to defaultChatId.
	 * @parseMode      "", "HTML", "MarkdownV2" or "Markdown".
	 * @silent         Deliver without a notification sound.
	 * @disablePreview Do not show a link preview.
	 * @options        Any other sendMessage parameters, such as message_thread_id
	 *                 or reply_markup. Struct and array values are sent as JSON.
	 *
	 * Returns a struct with: ok, statusCode, errorCode, description, retryAfter,
	 * parts (messages needed), sent (messages delivered), messageIds, responses.
	 */
	public struct function sendMessage(
		required string text,
		string chatId="",
		string parseMode="",
		boolean silent=false,
		boolean disablePreview=false,
		struct options=structNew()
	) {
		local.out = [
			"ok": javacast( "boolean", 0 ),
			"statusCode": javacast( "int", 0 ),
			"errorCode": javacast( "int", 0 ),
			"description": "",
			"retryAfter": javacast( "int", 0 ),
			"parts": javacast( "int", 0 ),
			"sent": javacast( "int", 0 ),
			"messageIds": [],
			"responses": []
		];

		local.chatId = len( trim( arguments.chatId ) ) ? trim( arguments.chatId ) : variables.defaultChatId;
		if ( !len( local.chatId ) ) {
			local.out.description = "No chat ID was given and no default chat ID is set.";
			return local.out;
		}

		local.parseMode = normalizeParseMode( arguments.parseMode );
		if ( local.parseMode eq "?" ) {
			local.out.description = "Unknown parse mode. Use one of: " & variables.PARSE_MODES;
			return local.out;
		}

		local.parts = splitText( arguments.text, variables.MAX_TEXT_LENGTH );
		local.out.parts = javacast( "int", arrayLen( local.parts ) );
		if ( !arrayLen( local.parts ) ) {
			local.out.description = "The message text is empty.";
			return local.out;
		}

		for ( local.part in local.parts ) {
			local.fields = [
				"chat_id": local.chatId,
				"text": local.part
			];
			if ( len( local.parseMode ) ) {
				local.fields[ "parse_mode" ] = local.parseMode;
			}
			if ( arguments.silent ) {
				local.fields[ "disable_notification" ] = "true";
			}
			if ( arguments.disablePreview ) {
				local.fields[ "link_preview_options" ] = '{"is_disabled":true}';
			}
			structAppend( local.fields, arguments.options, true );

			local.response = this.apiCall( "sendMessage", local.fields );
			arrayAppend( local.out.responses, local.response );
			local.out.statusCode = local.response.statusCode;

			if ( !local.response.ok ) {
				local.out.errorCode = local.response.errorCode;
				local.out.description = local.response.description;
				local.out.retryAfter = local.response.retryAfter;
				return local.out;
			}

			local.out.sent = javacast( "int", local.out.sent + 1 );
			if ( isStruct( local.response.result ) && structKeyExists( local.response.result, "message_id" ) ) {
				arrayAppend( local.out.messageIds, formatId( local.response.result.message_id ) );
			}
		}

		local.out.ok = javacast( "boolean", 1 );
		return local.out;
	}

	/**
	 * Sends a file of any type (up to 50 MB) as a document.
	 *
	 * @file      Absolute path of a local file, or an http(s) URL that
	 *            Telegram should fetch itself.
	 * @caption   Optional text shown with the file, up to 1,024 characters.
	 * @chatId    Numeric chat ID or @channelusername. Falls back to defaultChatId.
	 * @fileName  The name the recipient sees. Defaults to the file's own name.
	 * @parseMode Formatting of the caption: "", "HTML", "MarkdownV2" or "Markdown".
	 * @silent    Deliver without a notification sound.
	 * @options   Any other sendDocument parameters.
	 *
	 * Returns the apiCall() struct plus messageId.
	 */
	public struct function sendDocument(
		required string file,
		string caption="",
		string chatId="",
		string fileName="",
		string parseMode="",
		boolean silent=false,
		struct options=structNew()
	) {
		return variables.sendMedia( "sendDocument", "document", arguments.file, arguments.caption, arguments.chatId, arguments.fileName, arguments.parseMode, arguments.silent, arguments.options );
	}

	/**
	 * Sends an image (up to 10 MB) as a photo, which Telegram shows inline and
	 * compresses. Use sendDocument() to deliver an image untouched. Arguments
	 * and return value are the same as sendDocument().
	 */
	public struct function sendPhoto(
		required string file,
		string caption="",
		string chatId="",
		string fileName="",
		string parseMode="",
		boolean silent=false,
		struct options=structNew()
	) {
		return variables.sendMedia( "sendPhoto", "photo", arguments.file, arguments.caption, arguments.chatId, arguments.fileName, arguments.parseMode, arguments.silent, arguments.options );
	}

	/**
	 * Calls any Bot API method that takes one file (sendVideo, sendAudio,
	 * sendVoice, sendAnimation and so on).
	 *
	 * A local file is copied into a randomly named directory under the temp
	 * directory, uploaded from there and deleted again. Adobe ColdFusion 2016
	 * and 2018 send the full local path as the multipart file name, so staging
	 * keeps your real directory structure from reaching Telegram. Telegram
	 * itself only ever shows the recipient the bare file name.
	 *
	 * @apiMethod The Bot API method, such as "sendVideo".
	 * @fileField The parameter that carries the file, such as "video".
	 * @file      Absolute path of a local file, or an http(s) URL.
	 * @params    The method's other parameters.
	 * @fileName  The name the recipient sees. Defaults to the file's own name.
	 */
	public struct function apiUpload(
		required string apiMethod,
		required string fileField,
		required string file,
		struct params=structNew(),
		string fileName=""
	) {
		local.params = duplicate( arguments.params );
		local.source = trim( arguments.file );

		// A URL is not uploaded: Telegram downloads it.
		if ( javaFind( local.source, "(?i)^https?://" ) ) {
			local.params[ arguments.fileField ] = local.source;
			return this.apiCall( arguments.apiMethod, local.params );
		}

		if ( !len( local.source ) || !fileExists( local.source ) ) {
			local.out = emptyResult();
			local.out.description = "File not found: " & safeFileName( local.source );
			return local.out;
		}

		local.name = safeFileName( len( trim( arguments.fileName ) ) ? arguments.fileName : local.source );
		local.stageDir = variables.tempDirectory & "tgcfc-" & lCase( replace( createUUID(), "-", "", "all" ) );
		try {
			directoryCreate( local.stageDir );
			local.staged = local.stageDir & "/" & local.name;
			fileCopy( local.source, local.staged );
			local.files = structNew();
			local.files[ arguments.fileField ] = local.staged;
			local.out = this.apiCall( arguments.apiMethod, local.params, local.files );
		} catch ( any e ) {
			local.out = emptyResult();
			local.out.description = "Could not stage the file for upload: " & redact( e.message );
		} finally {
			removeQuietly( local.stageDir );
		}
		return local.out;
	}

	/**
	 * Confirms that the bot token works. On success, result holds the bot's
	 * id, first_name and username.
	 */
	public struct function getMe() {
		return this.apiCall( "getMe" );
	}

	/**
	 * Lists the chats that have recently written to the bot, which is the
	 * easiest way to find your chat ID: send the bot any message, then call
	 * this. Telegram keeps updates for about 24 hours, and returns an error
	 * here if the bot has a webhook set.
	 *
	 * Returns a struct with: ok, description, updates (how many updates
	 * Telegram returned), chats. Each chat is a struct with id, type, name
	 * and username. An empty chats array with ok=true means nobody has
	 * written to the bot recently, or something else already read the updates.
	 */
	public struct function findChats() {
		local.out = [
			"ok": javacast( "boolean", 0 ),
			"description": "",
			"updates": javacast( "int", 0 ),
			"chats": []
		];

		local.response = this.apiCall( "getUpdates", [ "limit": "100" ] );
		local.out.ok = local.response.ok;
		local.out.description = local.response.description;
		if ( !local.response.ok || !isArray( local.response.result ) ) {
			return local.out;
		}
		local.out.updates = javacast( "int", arrayLen( local.response.result ) );
		if ( !local.out.updates ) {
			local.out.description = "Telegram has no pending updates for this bot. Send the bot a message, then try again.";
		}
		local.out.chats = this.chatsFromUpdates( local.response.result );
		return local.out;
	}

	/**
	 * Picks the distinct chats out of a getUpdates result array. Each chat is
	 * a struct with id, type, name and username.
	 */
	public array function chatsFromUpdates( required array updates ) {
		local.out = [ "chats": [] ];
		local.seen = structNew();
		local.containers = "message,edited_message,channel_post,edited_channel_post,business_message,my_chat_member,chat_member,chat_join_request";
		for ( local.update in arguments.updates ) {
			if ( !isStruct( local.update ) ) {
				continue;
			}
			for ( local.container in listToArray( local.containers ) ) {
				if ( !structKeyExists( local.update, local.container ) || !isStruct( local.update[ local.container ] ) ) {
					continue;
				}
				local.item = local.update[ local.container ];
				if ( !structKeyExists( local.item, "chat" ) || !isStruct( local.item.chat ) || !structKeyExists( local.item.chat, "id" ) ) {
					continue;
				}
				local.chat = local.item.chat;
				local.id = formatId( local.chat.id );
				if ( structKeyExists( local.seen, local.id ) ) {
					continue;
				}
				local.seen[ local.id ] = 1;

				local.name = "";
				if ( structKeyExists( local.chat, "title" ) ) {
					local.name = local.chat.title;
				} else {
					if ( structKeyExists( local.chat, "first_name" ) ) {
						local.name = local.chat.first_name;
					}
					if ( structKeyExists( local.chat, "last_name" ) ) {
						local.name = trim( local.name & " " & local.chat.last_name );
					}
				}
				arrayAppend( local.out.chats, [
					"id": local.id,
					"type": structKeyExists( local.chat, "type" ) ? local.chat.type : "",
					"name": local.name,
					"username": structKeyExists( local.chat, "username" ) ? local.chat.username : ""
				] );
			}
		}
		return local.out.chats;
	}

	/**
	 * Calls any Bot API method by name, for anything this component has no
	 * dedicated method for.
	 *
	 * Returns a struct with: ok, statusCode (HTTP status, 0 when Telegram could
	 * not be reached), errorCode, description, retryAfter (seconds, set when
	 * Telegram rate-limits the bot), result (whatever Telegram returned).
	 *
	 * @files Optional struct of parameter name = absolute file path. When
	 *        given, the request is sent as multipart/form-data and each file
	 *        is uploaded from exactly that path. Prefer apiUpload(), which
	 *        stages the file first.
	 */
	public struct function apiCall( required string apiMethod, struct params=structNew(), struct files=structNew() ) {
		local.out = emptyResult();

		if ( !javaFind( arguments.apiMethod, "^[A-Za-z]+$" ) ) {
			local.out.description = "Invalid Bot API method name.";
			return local.out;
		}

		local.http = variables.sendRequest( arguments.apiMethod, arguments.params, arguments.files );
		local.out.statusCode = javacast( "int", val( local.http.statusCode ) );

		if ( len( local.http.body ) && isJSON( local.http.body ) ) {
			local.data = deserializeJSON( local.http.body );
			if ( isStruct( local.data ) ) {
				if ( structKeyExists( local.data, "ok" ) && isBoolean( local.data.ok ) && local.data.ok ) {
					local.out.ok = javacast( "boolean", 1 );
				}
				if ( structKeyExists( local.data, "result" ) ) {
					local.out.result = local.data.result;
				}
				if ( structKeyExists( local.data, "description" ) && isSimpleValue( local.data.description ) ) {
					local.out.description = local.data.description;
				}
				if ( structKeyExists( local.data, "error_code" ) && isNumeric( local.data.error_code ) ) {
					local.out.errorCode = javacast( "int", val( local.data.error_code ) );
				}
				if (
					structKeyExists( local.data, "parameters" ) && isStruct( local.data.parameters )
					&& structKeyExists( local.data.parameters, "retry_after" ) && isNumeric( local.data.parameters.retry_after )
				) {
					local.out.retryAfter = javacast( "int", val( local.data.parameters.retry_after ) );
				}
			}
		}

		if ( !local.out.ok && !len( local.out.description ) ) {
			local.out.description = len( local.http.error )
				? local.http.error
				: "Unexpected response from Telegram (HTTP " & local.out.statusCode & ").";
		}
		local.out.description = redact( local.out.description );
		return local.out;
	}

	/**
	 * Splits text into pieces no longer than the limit. Prefers to break at a
	 * line break, then at a space, and only cuts mid-word when the second half
	 * of a piece has neither. Whitespace-only pieces are dropped.
	 *
	 * Splitting knows nothing about HTML or Markdown, so a formatted message
	 * over the limit can be cut inside a tag and rejected by Telegram.
	 */
	public array function splitText( required string text, numeric limit=4096 ) {
		local.parts = [];
		local.limit = javacast( "int", max( 1, int( val( arguments.limit ) ) ) );
		local.remaining = javacast( "string", arguments.text );

		while ( len( local.remaining ) gt local.limit ) {
			local.chunk = javacast( "string", local.remaining.substring( javacast( "int", 0 ), local.limit ) );
			// lastIndexOf is zero-based, so it equals the number of characters before the separator.
			local.skip = 1;
			local.cut = local.chunk.lastIndexOf( javacast( "string", chr( 10 ) ) );
			if ( local.cut lt local.limit / 2 ) {
				local.cut = local.chunk.lastIndexOf( javacast( "string", " " ) );
			}
			if ( local.cut lt local.limit / 2 ) {
				local.cut = local.limit;
				local.skip = 0;
				// Do not cut between the two halves of a surrogate pair (emoji and the like).
				if ( local.cut gt 1 ) {
					local.codePoint = local.chunk.codePointAt( javacast( "int", local.cut - 1 ) );
					if ( local.codePoint gte 55296 && local.codePoint lte 56319 ) {
						local.cut = local.cut - 1;
					}
				}
			}
			local.part = local.remaining.substring( javacast( "int", 0 ), javacast( "int", local.cut ) );
			if ( len( trim( local.part ) ) ) {
				arrayAppend( local.parts, local.part );
			}
			local.remaining = javacast( "string", local.remaining.substring( javacast( "int", local.cut + local.skip ) ) );
		}

		if ( len( trim( local.remaining ) ) ) {
			arrayAppend( local.parts, local.remaining );
		}
		return local.parts;
	}

	/**
	 * Escapes text for use inside a parseMode="HTML" message. Telegram only
	 * needs these three characters escaped. Do not use encodeForHTML() here:
	 * it emits named entities such as &eacute; and &mdash;, and Telegram
	 * supports only &lt; &gt; &amp; and &quot;.
	 */
	public string function escapeHtml( required string text ) {
		local.result = replace( arguments.text, "&", "&amp;", "all" );
		local.result = replace( local.result, "<", "&lt;", "all" );
		return replace( local.result, ">", "&gt;", "all" );
	}

	/**
	 * Escapes text for use inside a parseMode="MarkdownV2" message.
	 */
	public string function escapeMarkdownV2( required string text ) {
		return javaReplace( arguments.text, "([_*\[\]()~`>##+\-=|{}.!\\])", "\\$1" );
	}

	/**
	 * Returns a chat or message ID as a plain string of digits, whatever
	 * numeric type the engine's deserializeJSON() chose for it. Chat IDs go
	 * past 32 bits (-1001234567890), so this guards against one ever being
	 * printed as a double in scientific notation.
	 */
	public string function formatId( required any value ) {
		if ( !isSimpleValue( arguments.value ) ) {
			return "";
		}
		local.text = trim( javacast( "string", arguments.value ) );
		try {
			return createObject( "java", "java.math.BigDecimal" ).init( javacast( "string", local.text ) ).toBigInteger().toString();
		} catch ( any e ) {
			return local.text;
		}
	}

	// ---------------------------------------------------------------- private

	/**
	 * Performs the HTTP request. Returns statusCode (0 when the request never
	 * reached Telegram), body and error. Kept separate so a test double can
	 * override it.
	 */
	private struct function sendRequest( required string apiMethod, required struct fields, struct files=structNew() ) {
		local.out = [
			"statusCode": javacast( "int", 0 ),
			"body": "",
			"error": ""
		];
		local.endpoint = variables.apiBaseUrl & "/bot" & variables.botToken & "/" & arguments.apiMethod;
		local.hasFiles = !structIsEmpty( arguments.files );
		local.httpMethod = ( structIsEmpty( arguments.fields ) && !local.hasFiles ) ? "get" : "post";

		try {
			cfhttp(
				url=local.endpoint,
				method=local.httpMethod,
				multipart=local.hasFiles,
				result="local.httpResult",
				timeout=( local.hasFiles ? variables.uploadTimeout : variables.timeout ),
				charset="utf-8",
				getAsBinary="never",
				throwOnError=false,
				redirect=false,
				userAgent="Telegram.cfc"
			) {
				for ( local.fileField in arguments.files ) {
					cfhttpparam( type="file", name=local.fileField, file=javacast( "string", arguments.files[ local.fileField ] ) );
				}
				for ( local.key in arguments.fields ) {
					local.value = arguments.fields[ local.key ];
					if ( !isSimpleValue( local.value ) ) {
						local.value = serializeJSON( local.value );
					}
					cfhttpparam( type="formfield", name=local.key, value=javacast( "string", local.value ) );
				}
			}

			local.out.statusCode = javacast( "int", val( local.httpResult.statusCode ) );
			local.body = local.httpResult.fileContent;
			if ( !isSimpleValue( local.body ) ) {
				local.body = toString( local.body, "utf-8" );
			}
			local.out.body = local.body;
			if ( local.out.statusCode eq 0 ) {
				local.out.error = ( structKeyExists( local.httpResult, "errorDetail" ) && len( local.httpResult.errorDetail ) )
					? local.httpResult.errorDetail
					: "Could not connect to Telegram.";
			}
		} catch ( any e ) {
			local.out.error = e.message;
		}

		local.out.error = redact( local.out.error );
		return local.out;
	}

	/**
	 * Shared body of sendDocument() and sendPhoto().
	 */
	private struct function sendMedia(
		required string apiMethod,
		required string fileField,
		required string file,
		required string caption,
		required string chatId,
		required string fileName,
		required string parseMode,
		required boolean silent,
		required struct options
	) {
		local.out = emptyResult();
		local.out[ "messageId" ] = "";

		local.chatId = len( trim( arguments.chatId ) ) ? trim( arguments.chatId ) : variables.defaultChatId;
		if ( !len( local.chatId ) ) {
			local.out.description = "No chat ID was given and no default chat ID is set.";
			return local.out;
		}
		local.parseMode = normalizeParseMode( arguments.parseMode );
		if ( local.parseMode eq "?" ) {
			local.out.description = "Unknown parse mode. Use one of: " & variables.PARSE_MODES;
			return local.out;
		}

		local.params = [ "chat_id": local.chatId ];
		if ( len( arguments.caption ) ) {
			local.params[ "caption" ] = arguments.caption;
			if ( len( local.parseMode ) ) {
				local.params[ "parse_mode" ] = local.parseMode;
			}
		}
		if ( arguments.silent ) {
			local.params[ "disable_notification" ] = "true";
		}
		structAppend( local.params, arguments.options, true );

		local.response = this.apiUpload( arguments.apiMethod, arguments.fileField, arguments.file, local.params, arguments.fileName );
		structAppend( local.out, local.response, true );
		if ( local.out.ok && isStruct( local.out.result ) && structKeyExists( local.out.result, "message_id" ) ) {
			local.out.messageId = formatId( local.out.result.message_id );
		}
		return local.out;
	}

	private struct function emptyResult() {
		return [
			"ok": javacast( "boolean", 0 ),
			"statusCode": javacast( "int", 0 ),
			"errorCode": javacast( "int", 0 ),
			"description": "",
			"retryAfter": javacast( "int", 0 ),
			"result": ""
		];
	}

	/**
	 * Returns Telegram's spelling of a parse mode, "" for none, or "?" when
	 * the value is not one Telegram knows.
	 */
	private string function normalizeParseMode( required string parseMode ) {
		if ( !len( trim( arguments.parseMode ) ) ) {
			return "";
		}
		local.position = listFindNoCase( variables.PARSE_MODES, trim( arguments.parseMode ) );
		return local.position ? listGetAt( variables.PARSE_MODES, local.position ) : "?";
	}

	/**
	 * Reduces a path or name to a bare file name that is safe on any file system.
	 */
	private string function safeFileName( required string name ) {
		local.result = javaReplace( arguments.name, "^.*[\\/]", "" );
		local.result = trim( javaReplace( local.result, "[\x00-\x1F<>:""|?*]", "_" ) );
		return ( len( local.result ) && !javaFind( local.result, "^\.+$" ) ) ? local.result : "file";
	}

	private void function removeQuietly( required string directory ) {
		try {
			if ( directoryExists( arguments.directory ) ) {
				directoryDelete( arguments.directory, true );
			}
		} catch ( any ignored ) {}
	}

	/**
	 * Removes the bot token from text that is about to leave the component.
	 */
	private string function redact( required string text ) {
		return replace( arguments.text, variables.botToken, "[bot token]", "all" );
	}

	private string function javaReplace( required string text, required string pattern, required string replacement ) {
		return javacast( "string", arguments.text ).replaceAll( javacast( "string", arguments.pattern ), javacast( "string", arguments.replacement ) );
	}

	private boolean function javaFind( required string text, required string pattern ) {
		return createObject( "java", "java.util.regex.Pattern" )
			.compile( javacast( "string", arguments.pattern ) )
			.matcher( javacast( "string", arguments.text ) )
			.find();
	}

}
