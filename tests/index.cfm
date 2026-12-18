<cfsetting enablecfoutputonly="true" showdebugoutput="false">
<!---
	Tests for Telegram.cfc. No test framework and no network access needed:
	StubTelegram.cfc records the requests instead of sending them.
	Open /tests/index.cfm. The response is plain text, HTTP 200 when every
	check passes and HTTP 500 when any fails.
--->
<cfscript>
request.results = [];
request.failed = 0;

function check( required string label, required boolean passed, string detail="" ) {
	arrayAppend( request.results, ( arguments.passed ? "PASS  " : "FAIL  " ) & arguments.label & ( ( !arguments.passed && len( arguments.detail ) ) ? "  [" & arguments.detail & "]" : "" ) );
	if ( !arguments.passed ) {
		request.failed = request.failed + 1;
	}
}

function newStub( string defaultChatId="111" ) {
	var initArgs = [
		"botToken": "123456:TEST-TOKEN",
		"defaultChatId": arguments.defaultChatId
	];
	return new telegram.tests.StubTelegram( argumentCollection=initArgs );
}

function repeat( required string text, required numeric count ) {
	return repeatString( arguments.text, arguments.count );
}

try {

	// --- init
	threw = false;
	try {
		emptyArgs = [ "botToken": "  " ];
		new telegram.Telegram( argumentCollection=emptyArgs );
	} catch ( any e ) {
		threw = ( e.type eq "Telegram.MissingToken" );
	}
	check( "init throws Telegram.MissingToken on an empty token", threw );

	// --- basic send
	t = newStub();
	r = t.sendMessage( text="Hello" );
	calls = t.getCalls();
	check( "basic send is ok", r.ok );
	check( "basic send makes one request", arrayLen( calls ) eq 1, arrayLen( calls ) );
	check( "basic send calls sendMessage", calls[ 1 ].apiMethod eq "sendMessage" );
	check( "basic send uses the default chat ID", calls[ 1 ].fields.chat_id eq "111" );
	check( "basic send passes the text", calls[ 1 ].fields.text eq "Hello" );
	check( "basic send adds no optional fields", structCount( calls[ 1 ].fields ) eq 2, structKeyList( calls[ 1 ].fields ) );
	check( "basic send reports the message ID", arrayLen( r.messageIds ) eq 1 && r.messageIds[ 1 ] eq "1", serializeJSON( r.messageIds ) );
	check( "basic send reports parts and sent", r.parts eq 1 && r.sent eq 1 );
	check( "basic send reports HTTP 200", r.statusCode eq 200 );

	// --- options
	t = newStub();
	r = t.sendMessage( text="Hi", chatId="-100222", parseMode="html", silent=true, disablePreview=true, options=[ "message_thread_id": "7", "reply_markup": [ "remove_keyboard": javacast( "boolean", 1 ) ] ] );
	f = t.getCalls()[ 1 ].fields;
	check( "chatId argument overrides the default", f.chat_id eq "-100222" );
	check( "parse mode is normalized to Telegram's spelling", compare( f.parse_mode, "HTML" ) eq 0, f.parse_mode );
	check( "silent sets disable_notification", f.disable_notification eq "true" );
	check( "disablePreview sets link_preview_options", f.link_preview_options eq '{"is_disabled":true}' );
	check( "extra options are passed through", f.message_thread_id eq "7" && isStruct( f.reply_markup ) );

	t = newStub();
	r = t.sendMessage( text="12345" );
	check( "numeric-looking text is sent unchanged", compare( t.getCalls()[ 1 ].fields.text, "12345" ) eq 0 );

	// --- validation, no request made
	t = newStub();
	r = t.sendMessage( text="Hi", parseMode="bbcode" );
	check( "unknown parse mode is rejected without a request", !r.ok && arrayLen( t.getCalls() ) eq 0 && len( r.description ) );

	t = newStub( defaultChatId="" );
	r = t.sendMessage( text="Hi" );
	check( "missing chat ID is rejected without a request", !r.ok && arrayLen( t.getCalls() ) eq 0 && len( r.description ) );

	t = newStub();
	r = t.sendMessage( text="   " & chr( 10 ) );
	check( "empty text is rejected without a request", !r.ok && arrayLen( t.getCalls() ) eq 0 && len( r.description ) );

	r = t.apiCall( "../getMe" );
	check( "apiCall rejects a method name that is not letters", !r.ok && arrayLen( t.getCalls() ) eq 0 );

	// --- splitting
	t = newStub();
	parts = t.splitText( repeat( "a", 9000 ) );
	check( "unbroken text is hard cut at 4096", arrayLen( parts ) eq 3 && len( parts[ 1 ] ) eq 4096 && len( parts[ 2 ] ) eq 4096 && len( parts[ 3 ] ) eq 808, arrayLen( parts ) );

	parts = t.splitText( repeat( "a", 4096 ) );
	check( "text of exactly 4096 characters is one part", arrayLen( parts ) eq 1 );

	words = repeat( "word ", 2000 );
	parts = t.splitText( words );
	tooLong = false;
	joined = "";
	for ( p in parts ) {
		if ( len( p ) gt 4096 ) {
			tooLong = true;
		}
		joined = listAppend( joined, p, " " );
	}
	check( "long text splits into parts within the limit", arrayLen( parts ) eq 3 && !tooLong, arrayLen( parts ) );
	check( "splitting at spaces loses no words", trim( joined ) eq trim( words ) );
	check( "parts break at a space, not mid-word", right( parts[ 1 ], 4 ) eq "word" && left( parts[ 2 ], 4 ) eq "word" );

	text = repeat( "a", 3000 ) & chr( 10 ) & repeat( "b ", 1000 );
	parts = t.splitText( text );
	check( "a line break is preferred over a later space", arrayLen( parts ) eq 2 && len( parts[ 1 ] ) eq 3000, len( parts[ 1 ] ) );

	emoji = chr( 55357 ) & chr( 56832 );
	parts = t.splitText( repeat( "a", 4095 ) & emoji & "b" );
	check( "a hard cut does not split a surrogate pair", arrayLen( parts ) eq 2 && len( parts[ 1 ] ) eq 4095 && left( parts[ 2 ], 2 ) eq emoji, len( parts[ 1 ] ) );

	parts = t.splitText( "abcdef", 4 );
	check( "splitText honors a custom limit", arrayLen( parts ) eq 2 && parts[ 1 ] eq "abcd" && parts[ 2 ] eq "ef" );

	t = newStub();
	r = t.sendMessage( text=repeat( "word ", 2000 ) );
	check( "a long message is sent as several requests", r.ok && r.parts eq 3 && r.sent eq 3 && arrayLen( t.getCalls() ) eq 3 && arrayLen( r.messageIds ) eq 3 );

	// --- failures
	t = newStub();
	t.queueResponse( 400, '{"ok":false,"error_code":400,"description":"Bad Request: chat not found"}' );
	r = t.sendMessage( text="Hi" );
	check( "a Telegram error is reported", !r.ok && r.statusCode eq 400 && r.errorCode eq 400 && r.description eq "Bad Request: chat not found", serializeJSON( r ) );

	t = newStub();
	t.queueResponse( 200, '{"ok":true,"result":{"message_id":5}}' );
	t.queueResponse( 429, '{"ok":false,"error_code":429,"description":"Too Many Requests: retry after 12","parameters":{"retry_after":12}}' );
	r = t.sendMessage( text=repeat( "word ", 2000 ) );
	check( "sending stops at the first failed part", !r.ok && r.parts eq 3 && r.sent eq 1 && arrayLen( t.getCalls() ) eq 2 );
	check( "retry_after is reported", r.retryAfter eq 12 && r.errorCode eq 429 );

	t = newStub();
	t.queueResponse( 0, "", "Connection refused for https://api.telegram.org/bot123456:TEST-TOKEN/sendMessage" );
	r = t.sendMessage( text="Hi" );
	check( "a connection failure is reported", !r.ok && r.statusCode eq 0 && len( r.description ) );
	check( "the bot token is removed from error text", !( r.description contains "TEST-TOKEN" ) && r.description contains "[bot token]", r.description );

	t = newStub();
	t.queueResponse( 502, "<html>Bad Gateway</html>" );
	r = t.sendMessage( text="Hi" );
	check( "a non-JSON response is reported", !r.ok && r.statusCode eq 502 && r.description contains "502", r.description );

	// --- getMe, findChats, IDs
	t = newStub();
	t.queueResponse( 200, '{"ok":true,"result":{"id":123456,"is_bot":true,"first_name":"Notifier","username":"notifier_bot"}}' );
	r = t.getMe();
	check( "getMe returns the bot", r.ok && r.result.username eq "notifier_bot" && structIsEmpty( t.getCalls()[ 1 ].fields ) );

	t = newStub();
	t.queueResponse( 200, '{"ok":true,"result":['
		& '{"update_id":1,"message":{"message_id":1,"chat":{"id":987654321,"type":"private","first_name":"Ada","last_name":"Lovelace","username":"ada"},"text":"hi"}},'
		& '{"update_id":2,"message":{"message_id":2,"chat":{"id":987654321,"type":"private","first_name":"Ada"},"text":"again"}},'
		& '{"update_id":3,"channel_post":{"message_id":9,"chat":{"id":-1001234567890,"type":"channel","title":"Build alerts"},"text":"x"}},'
		& '{"update_id":4,"poll":{"id":"1"}}'
		& ']}' );
	r = t.findChats();
	check( "findChats lists each chat once", r.ok && arrayLen( r.chats ) eq 2, serializeJSON( r ) );
	if ( arrayLen( r.chats ) eq 2 ) {
		check( "findChats reads a private chat", compare( r.chats[ 1 ].id, "987654321" ) eq 0 && r.chats[ 1 ].name eq "Ada Lovelace" && r.chats[ 1 ].username eq "ada" && r.chats[ 1 ].type eq "private" );
		check( "findChats prints a large channel ID as digits", compare( r.chats[ 2 ].id, "-1001234567890" ) eq 0 && r.chats[ 2 ].name eq "Build alerts", r.chats[ 2 ].id );
	}

	// A private /start message exactly as Telegram sends it, with a user ID above 2^31.
	t = newStub();
	t.queueResponse( 200, '{"ok":true,"result":[{"update_id":403217655,"message":{"message_id":3,"from":{"id":8123456789,"is_bot":false,"first_name":"Ada","username":"AdaL","language_code":"en"},"chat":{"id":8123456789,"first_name":"Ada","username":"AdaL","type":"private"},"date":1795140360,"text":"/start","entities":[{"offset":0,"length":6,"type":"bot_command"}]}}]}' );
	r = t.findChats();
	check( "findChats reads a real-world /start update", r.ok && r.updates eq 1 && arrayLen( r.chats ) eq 1 && compare( r.chats[ 1 ].id, "8123456789" ) eq 0 && r.chats[ 1 ].username eq "AdaL", serializeJSON( r ) );

	t = newStub();
	t.queueResponse( 200, '{"ok":true,"result":[]}' );
	r = t.findChats();
	check( "findChats explains an empty update list", r.ok && r.updates eq 0 && arrayLen( r.chats ) eq 0 && r.description contains "Send the bot a message", serializeJSON( r ) );

	t = newStub();
	t.queueResponse( 409, '{"ok":false,"error_code":409,"description":"Conflict: can''t use getUpdates method while webhook is active"}' );
	r = t.findChats();
	check( "findChats reports a Telegram error", !r.ok && arrayLen( r.chats ) eq 0 && r.description contains "webhook" );

	check( "formatId handles a deserialized large integer", compare( t.formatId( deserializeJSON( '{"id":-1001234567890}' ).id ), "-1001234567890" ) eq 0 );
	check( "formatId leaves a channel username alone", t.formatId( "@mychannel" ) eq "@mychannel" );

	// --- file uploads
	sourceDir = getTempDirectory() & "tgcfc-test-" & lCase( replace( createUUID(), "-", "", "all" ) );
	directoryCreate( sourceDir );
	sourceFile = sourceDir & "/report 2026.txt";
	// cffile with addNewLine=false, not fileWrite(): ACF 2025 fileWrite() appends a line break.
	cffile( action="write", file=sourceFile, output="file body", addNewLine=false );
	sourceBody = fileRead( sourceFile );
	check( "the test file holds exactly what was written", compare( sourceBody, "file body" ) eq 0, len( sourceBody ) );

	t = newStub();
	r = t.sendDocument( file=sourceFile, caption="Nightly <b>report</b>", parseMode="html", silent=true );
	calls = t.getCalls();
	check( "sendDocument is ok and reports the message ID", r.ok && r.messageId eq "1", serializeJSON( r ) );
	check( "sendDocument makes one sendDocument request", arrayLen( calls ) eq 1 && calls[ 1 ].apiMethod eq "sendDocument" );
	if ( arrayLen( calls ) eq 1 && structKeyExists( calls[ 1 ].files, "document" ) ) {
		doc = calls[ 1 ].files.document;
		check( "the file goes in the document field under its own name", compare( doc.name, "report 2026.txt" ) eq 0, doc.name );
		check( "the upload is a staged copy, not the original path", doc.existed && doc.content eq sourceBody &&!( doc.path contains "tgcfc-test-" ) && doc.path contains "tgcfc-", doc.path );
		check( "the staged copy and its directory are deleted afterwards", !fileExists( doc.path ) && !directoryExists( getDirectoryFromPath( doc.path ) ) );
		check( "the original file is left alone", fileExists( sourceFile ) && fileRead( sourceFile ) eq sourceBody );
	} else {
		check( "sendDocument passes the file to the request", false );
	}
	f = calls[ 1 ].fields;
	check( "sendDocument passes chat, caption, parse mode and silent", f.chat_id eq "111" && f.caption eq "Nightly <b>report</b>" && compare( f.parse_mode, "HTML" ) eq 0 && f.disable_notification eq "true" && !structKeyExists( f, "document" ) );

	t = newStub();
	r = t.sendDocument( file=sourceFile, fileName="..\..\evil/na:me?.txt", chatId="222" );
	doc = t.getCalls()[ 1 ].files.document;
	check( "fileName renames the upload and cannot escape the staging directory", compare( doc.name, "na_me_.txt" ) eq 0 && doc.existed, doc.name );
	check( "no caption means no caption or parse_mode field", !structKeyExists( t.getCalls()[ 1 ].fields, "caption" ) && !structKeyExists( t.getCalls()[ 1 ].fields, "parse_mode" ) && t.getCalls()[ 1 ].fields.chat_id eq "222" );

	t = newStub();
	r = t.sendPhoto( file=sourceFile, caption="Chart" );
	check( "sendPhoto uses sendPhoto and the photo field", r.ok && t.getCalls()[ 1 ].apiMethod eq "sendPhoto" && structKeyExists( t.getCalls()[ 1 ].files, "photo" ) );

	t = newStub();
	r = t.sendDocument( file="https://example.com/files/report.pdf" );
	c = t.getCalls()[ 1 ];
	check( "a URL is passed to Telegram as a field, not uploaded", r.ok && structIsEmpty( c.files ) && c.fields.document eq "https://example.com/files/report.pdf" );

	t = newStub();
	r = t.sendPhoto( file="HTTPS://example.com/charts/today.png?size=large&v=2", caption="Chart", chatId="333", silent=true );
	c = t.getCalls()[ 1 ];
	check( "sendPhoto by URL sends the address in the photo field with no upload", r.ok && c.apiMethod eq "sendPhoto" && structIsEmpty( c.files ) && compare( c.fields.photo, "HTTPS://example.com/charts/today.png?size=large&v=2" ) eq 0 && c.fields.chat_id eq "333" && c.fields.caption eq "Chart" && c.fields.disable_notification eq "true", serializeJSON( c.fields ) );
	t = newStub();
	r = t.sendDocument( file=sourceDir & "/missing.txt" );
	check( "a missing file is rejected without a request", !r.ok && arrayLen( t.getCalls() ) eq 0 && r.description contains "missing.txt" && !( r.description contains "tgcfc-test-" ), r.description );

	t = newStub( defaultChatId="" );
	r = t.sendDocument( file=sourceFile );
	check( "sendDocument without a chat ID is rejected without a request", !r.ok && arrayLen( t.getCalls() ) eq 0 );

	t = newStub();
	t.queueResponse( 413, '{"ok":false,"error_code":413,"description":"Request Entity Too Large"}' );
	r = t.sendDocument( file=sourceFile );
	doc = t.getCalls()[ 1 ].files.document;
	check( "a failed upload is reported and still cleaned up", !r.ok && r.errorCode eq 413 && r.messageId eq "" && !fileExists( doc.path ) );

	t = newStub();
	r = t.apiUpload( "sendVideo", "video", sourceFile, [ "chat_id": "111", "supports_streaming": "true" ] );
	c = t.getCalls()[ 1 ];
	check( "apiUpload works for other one-file methods", r.ok && c.apiMethod eq "sendVideo" && structKeyExists( c.files, "video" ) && c.fields.supports_streaming eq "true" );

	directoryDelete( sourceDir, true );

	// --- escaping
	check( "escapeHtml escapes the three characters Telegram needs", compare( t.escapeHtml( "a < b && c > d" ), "a &lt; b &amp;&amp; c &gt; d" ) eq 0 );
	check( "escapeMarkdownV2 escapes reserved characters", compare( t.escapeMarkdownV2( "1.5 (ok) [x] a_b ##1 c\d!" ), "1\.5 \(ok\) \[x\] a\_b \##1 c\\d\!" ) eq 0, t.escapeMarkdownV2( "1.5 (ok) [x] a_b ##1 c\d!" ) );

} catch ( any e ) {
	check( "the test run completed without an unexpected error", false, e.message & " " & ( structKeyExists( e, "detail" ) ? e.detail : "" ) );
}

engine = structKeyExists( server, "lucee" ) ? "Lucee " & server.lucee.version : server.coldfusion.productname & " " & server.coldfusion.productversion;
summary = ( arrayLen( request.results ) - request.failed ) & " passed, " & request.failed & " failed - " & engine;
</cfscript>
<cfif request.failed gt 0><cfheader statuscode="500"></cfif>
<cfcontent type="text/plain; charset=utf-8" reset="true"><cfoutput>#arrayToList( request.results, chr( 10 ) )##chr( 10 )##chr( 10 )##summary##chr( 10 )#</cfoutput>
