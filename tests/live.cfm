<cfsetting showdebugoutput="false" requesttimeout="300">
<!---
	Live tests for Telegram.cfc. Unlike tests/index.cfm, this page talks to the
	real Telegram Bot API and sends about 20 messages to the chat you name, so
	it needs a bot token and a chat ID. Use a chat you do not mind filling up.

	It only answers requests from this machine or a private network address.
	Token and chat ID come from the form, or from the TELEGRAM_BOT_TOKEN and
	TELEGRAM_CHAT_ID environment variables.

	For a dry run against a stand-in server on this machine, add
	?apiBaseUrl=http://127.0.0.1:port (loopback addresses only)
--->
<cfscript>
function liveEnv( required string name ) {
	var value = createObject( "java", "java.lang.System" ).getenv( javacast( "string", arguments.name ) );
	return isNull( value ) ? "" : trim( value );
}

function liveIsPrivateAddress( required string ip ) {
	return createObject( "java", "java.util.regex.Pattern" )
		.compile( "^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|::1$|0:0:0:0:0:0:0:1$)" )
		.matcher( javacast( "string", arguments.ip ) )
		.find();
}

function liveRemoveDirectory( required string directory ) {
	try {
		if ( directoryExists( arguments.directory ) ) {
			directoryDelete( arguments.directory, true );
		}
	} catch ( any ignored ) {}
}

// Records one row. "passed" is the verdict; "note" says what was checked or what to look for.
function liveRecord( required string name, required boolean passed, required struct result, string note="" ) {
	var detail = "";
	if ( structKeyExists( arguments.result, "statusCode" ) ) {
		detail = "HTTP " & arguments.result.statusCode;
	}
	if ( structKeyExists( arguments.result, "description" ) && len( arguments.result.description ) ) {
		detail = listAppend( detail, arguments.result.description, "|" );
	}
	arrayAppend( request.rows, [
		"name": arguments.name,
		"status": arguments.passed ? "PASS" : "FAIL",
		"detail": replace( detail, "|", " - ", "all" ),
		"note": arguments.note
	] );
	if ( !arguments.passed ) {
		request.failed = request.failed + 1;
	}
	// Stay well inside Telegram's per-chat rate limit.
	sleep( 400 );
}

function liveSkip( required string name, required string reason ) {
	arrayAppend( request.rows, [ "name": arguments.name, "status": "SKIP", "detail": arguments.reason, "note": "" ] );
}

// Digs a value out of nested structs without throwing: liveGet( result, "result.document.file_name" ).
function liveGet( required any data, required string path ) {
	var node = arguments.data;
	var key = "";
	for ( key in listToArray( arguments.path, "." ) ) {
		if ( !isStruct( node ) || !structKeyExists( node, key ) ) {
			return "";
		}
		node = node[ key ];
	}
	return node;
}
</cfscript>

<cfif !liveIsPrivateAddress( cgi.remote_addr )>
	<cfheader statuscode="403">
	<cfcontent type="text/plain; charset=utf-8" reset="true"><cfoutput>The live tests only run from a local or private network address.</cfoutput><cfabort>
</cfif>

<cfparam name="form.run" default="">
<cfparam name="form.botToken" default="">
<cfparam name="form.chatId" default="">
<cfparam name="form.photoUrl" default="https://www.mycfml.com/webart/press/51.jpg">
<cfparam name="url.apiBaseUrl" default="">

<cfscript>
request.rows = [];
request.failed = 0;
ran = false;
fatal = "";
envToken = liveEnv( "TELEGRAM_BOT_TOKEN" );
envChatId = liveEnv( "TELEGRAM_CHAT_ID" );
botToken = len( trim( form.botToken ) ) ? trim( form.botToken ) : envToken;
chatId = len( trim( form.chatId ) ) ? trim( form.chatId ) : envChatId;
engine = structKeyExists( server, "lucee" ) ? "Lucee " & server.lucee.version : "Adobe ColdFusion " & server.coldfusion.productversion;

if ( cgi.request_method eq "POST" && len( form.run ) ) {
	if ( !len( botToken ) || !len( chatId ) ) {
		fatal = "A bot token and a chat ID are both required.";
	} else {
		ran = true;
		initArgs = [ "botToken": botToken, "defaultChatId": chatId ];
		// Loopback only, so a crafted link cannot send the token to another host.
		if ( reFind( "^http://(127\.0\.0\.1|localhost):\d+$", trim( url.apiBaseUrl ) ) ) {
			initArgs[ "apiBaseUrl" ] = trim( url.apiBaseUrl );
		}
		telegram = new telegram.Telegram( argumentCollection=initArgs );
		workDir = getTempDirectory() & "tgcfc-live-" & lCase( replace( createUUID(), "-", "", "all" ) );
		stamp = dateFormat( now(), "yyyy-mm-dd" ) & " " & timeFormat( now(), "HH:mm:ss" );

		try {
			directoryCreate( workDir );

			// ---------------------------------------------------------- token
			r = telegram.getMe();
			liveRecord( "getMe()", r.ok, r, "Bot: @" & liveGet( r, "result.username" ) );
			if ( !r.ok ) {
				fatal = "The bot token was rejected, so the remaining tests were not run.";
			}

			if ( !len( fatal ) ) {

				// ------------------------------------------------------ text
				r = telegram.sendMessage( text="Telegram.cfc live tests started on " & engine & " at " & stamp & ". About 20 messages follow." );
				liveRecord( "sendMessage(), plain text", r.ok, r, "The start message." );
				firstMessageId = arrayLen( r.messageIds ) ? r.messageIds[ 1 ] : "";

				userText = "5 < 7 && 7 > 5 <script>";
				r = telegram.sendMessage( text="<b>HTML</b> <i>formatting</i> with <code>code</code> and escaped text: " & telegram.escapeHtml( userText ), parseMode="HTML" );
				liveRecord( "sendMessage(), HTML with escapeHtml()", r.ok, r, "Bold, italic and code should render. The text '" & userText & "' should show literally." );

				userText = "1.5 (ok) [x] a_b ##1 c-d! *not bold*";
				r = telegram.sendMessage( text="*MarkdownV2* _formatting_ with escaped text: " & telegram.escapeMarkdownV2( userText ), parseMode="MarkdownV2" );
				liveRecord( "sendMessage(), MarkdownV2 with escapeMarkdownV2()", r.ok, r, "'" & userText & "' should show literally, asterisks included." );

				// Accented letters, a euro sign and an emoji, built with chr() to keep this file ASCII.
				unicodeText = "Non-ASCII: caf" & chr( 233 ) & ", 10 " & chr( 8364 ) & ", rocket " & chr( 55357 ) & chr( 56960 );
				r = telegram.sendMessage( text=unicodeText );
				echoed = liveGet( r, "responses" );
				echoedText = ( isArray( echoed ) && arrayLen( echoed ) ) ? liveGet( echoed[ 1 ], "result.text" ) : "";
				liveRecord( "sendMessage(), non-ASCII text", r.ok && compare( echoedText, unicodeText ) eq 0, r, "Telegram must echo the text back unchanged. Look for the accent, the euro sign and the rocket." );

				r = telegram.sendMessage( text="Silent message with a link and no preview: https://www.mycfml.com/", silent=true, disablePreview=true );
				liveRecord( "sendMessage(), silent and disablePreview", r.ok, r, "No notification sound, and no preview card under the link." );

				longText = repeatString( "This is a long message that has to be split. ", 200 );
				r = telegram.sendMessage( text=longText );
				liveRecord( "sendMessage(), 9,000 characters", r.ok && r.parts eq 3 && r.sent eq 3 && arrayLen( r.messageIds ) eq 3, r, "Should arrive as 3 messages. parts=" & r.parts & ", sent=" & r.sent );

				button = [ "text": "Open myCFML", "url": "https://www.mycfml.com/" ];
				buttonRow = [ button ];
				keyboard = [ buttonRow ];
				markup = [ "inline_keyboard": keyboard ];
				r = telegram.sendMessage( text="A message with a link button under it.", options=[ "reply_markup": markup ] );
				echoed = liveGet( r, "responses" );
				hasMarkup = isArray( echoed ) && arrayLen( echoed ) && isStruct( liveGet( echoed[ 1 ], "result.reply_markup" ) );
				liveRecord( "sendMessage(), button through options", r.ok && hasMarkup, r, "One button labeled 'Open myCFML' under the message." );

				// ----------------------------------------------------- files
				textFile = workDir & "/live-test.txt";
				cffile( action="write", file=textFile, output="Telegram.cfc live test file, written " & stamp & ".", addNewLine=false );

				r = telegram.sendDocument( file=textFile, caption="sendDocument(): plain upload" );
				liveRecord( "sendDocument(), local file", r.ok && liveGet( r, "result.document.file_name" ) eq "live-test.txt", r, "File name reported by Telegram: '" & liveGet( r, "result.document.file_name" ) & "' (expected live-test.txt)" );

				r = telegram.sendDocument( file=textFile, fileName="renamed report.txt", caption="sendDocument(): <b>renamed</b>, HTML caption, silent", parseMode="HTML", silent=true );
				liveRecord( "sendDocument(), fileName, HTML caption, silent", r.ok && liveGet( r, "result.document.file_name" ) eq "renamed report.txt", r, "File name reported by Telegram: '" & liveGet( r, "result.document.file_name" ) & "' (expected renamed report.txt). 'renamed' should be bold." );

				r = telegram.apiUpload( "sendDocument", "document", textFile, [ "chat_id": chatId, "caption": "apiUpload(): called directly" ] );
				liveRecord( "apiUpload(), called directly", r.ok && liveGet( r, "result.document.file_name" ) eq "live-test.txt", r, "Same file again, sent through the generic upload method." );

				photoFile = workDir & "/live-test.png";
				photoReady = false;
				try {
					// Drawn with Java, not imageNew(): ACF 2021+ only has the image functions when the image package is installed.
					canvas = createObject( "java", "java.awt.image.BufferedImage" ).init( javacast( "int", 640 ), javacast( "int", 360 ), javacast( "int", 1 ) );
					graphics = canvas.createGraphics();
					graphics.setColor( createObject( "java", "java.awt.Color" ).init( javacast( "int", 42 ), javacast( "int", 171 ), javacast( "int", 238 ) ) );
					graphics.fillRect( javacast( "int", 0 ), javacast( "int", 0 ), javacast( "int", 640 ), javacast( "int", 360 ) );
					graphics.dispose();
					createObject( "java", "javax.imageio.ImageIO" ).write( canvas, javacast( "string", "png" ), createObject( "java", "java.io.File" ).init( javacast( "string", photoFile ) ) );
					photoReady = fileExists( photoFile );
				} catch ( any e ) {
					liveSkip( "sendPhoto(), local file", "This engine could not create a test image: " & e.message );
				}
				if ( photoReady ) {
					r = telegram.sendPhoto( file=photoFile, caption="sendPhoto(): local file" );
					liveRecord( "sendPhoto(), local file", r.ok && isArray( liveGet( r, "result.photo" ) ), r, "A plain blue rectangle, shown inline as a photo." );
				}

				if ( len( trim( form.photoUrl ) ) ) {
					r = telegram.sendPhoto( file=trim( form.photoUrl ), caption="sendPhoto(): by URL" );
					liveRecord( "sendPhoto(), by URL", r.ok && isArray( liveGet( r, "result.photo" ) ), r, "Telegram downloads " & trim( form.photoUrl ) & " itself." );
				} else {
					liveSkip( "sendPhoto(), by URL", "No photo URL was entered." );
				}

				// --------------------------------------------------- apiCall
				r = telegram.apiCall( "sendChatAction", [ "chat_id": chatId, "action": "typing" ] );
				liveRecord( "apiCall( sendChatAction )", r.ok, r, "Shows 'typing...' in the chat for a few seconds. Nothing is posted." );

				r = telegram.apiCall( "sendLocation", [ "chat_id": chatId, "latitude": "37.7749", "longitude": "-122.4194" ] );
				liveRecord( "apiCall( sendLocation )", r.ok && isStruct( liveGet( r, "result.location" ) ), r, "A map pin on San Francisco." );

				r = telegram.apiCall( "sendDice", [ "chat_id": chatId ] );
				diceValue = liveGet( r, "result.dice.value" );
				liveRecord( "apiCall( sendDice )", r.ok && isNumeric( diceValue ) && diceValue gte 1 && diceValue lte 6, r, "An animated die. Telegram says it rolled " & diceValue & "." );

				if ( len( firstMessageId ) ) {
					r = telegram.apiCall( "editMessageText", [ "chat_id": chatId, "message_id": firstMessageId, "text": "Telegram.cfc live tests on " & engine & " (this message was edited by the editMessageText test)." ] );
					liveRecord( "apiCall( editMessageText )", r.ok, r, "The very first message of this run should now say it was edited." );
				} else {
					liveSkip( "apiCall( editMessageText )", "The first message was not sent, so there is nothing to edit." );
				}

				r = telegram.sendMessage( text="This message is deleted by the next test. If you can still read it, deleteMessage failed." );
				if ( r.ok && arrayLen( r.messageIds ) ) {
					sleep( 1500 );
					r = telegram.apiCall( "deleteMessage", [ "chat_id": chatId, "message_id": r.messageIds[ 1 ] ] );
					liveRecord( "apiCall( deleteMessage )", r.ok, r, "The 'this message is deleted' message should be gone." );
				} else {
					liveRecord( "apiCall( deleteMessage )", false, r, "The message to delete could not be sent." );
				}

				// ------------------------------------- failures, on purpose
				r = telegram.sendMessage( text="An unescaped < in HTML mode <notatag>", parseMode="HTML" );
				liveRecord( "Expected failure: bad HTML", !r.ok && r.errorCode eq 400 && len( r.description ), r, "Telegram should reject this with error 400. Nothing arrives." );

				r = telegram.sendMessage( text="This should not arrive.", chatId="1" );
				liveRecord( "Expected failure: unknown chat", !r.ok && r.errorCode gte 400 && len( r.description ), r, "Telegram should answer 'chat not found' or similar. Nothing arrives." );

				r = telegram.sendDocument( file=workDir & "/does-not-exist.txt" );
				liveRecord( "Expected failure: missing file", !r.ok && r.statusCode eq 0 && r.description contains "does-not-exist.txt", r, "Rejected by the component before any request is made." );

				// ------------------------------------------------------ done
				r = telegram.sendMessage( text="Telegram.cfc live tests finished: " & ( arrayLen( request.rows ) - request.failed ) & " of " & arrayLen( request.rows ) & " rows passed or skipped, " & request.failed & " failed." );
				liveRecord( "sendMessage(), summary", r.ok, r, "The closing message." );
			}
		} catch ( any e ) {
			fatal = "The run stopped on an unexpected error: " & replace( e.message, botToken, "[bot token]", "all" );
			if ( structKeyExists( e, "tagContext" ) && isArray( e.tagContext ) && arrayLen( e.tagContext ) ) {
				fatal = fatal & " (line " & e.tagContext[ 1 ].line & ")";
			}
		}
		liveRemoveDirectory( workDir );
	}
}
</cfscript>

<cfif ran && ( request.failed gt 0 || len( fatal ) )><cfheader statuscode="500"></cfif>
<cfcontent type="text/html; charset=utf-8" reset="true"><!DOCTYPE html>
<html lang="en">
<head>
	<meta charset="utf-8">
	<meta name="viewport" content="width=device-width, initial-scale=1">
	<meta name="robots" content="noindex, nofollow">
	<title>Telegram.cfc live tests</title>
	<style>
		body { font-family: system-ui, "Segoe UI", Arial, sans-serif; line-height: 1.45; color: #1c2430; background: #f4f6f9; margin: 0; }
		main { max-width: 980px; margin: 0 auto; padding: 24px 16px 48px; }
		h1 { font-size: 1.5rem; margin: 0 0 4px; }
		h2 { font-size: 1.1rem; margin: 28px 0 8px; }
		p.lead { margin: 0 0 20px; color: #4a5565; }
		form { background: #fff; border: 1px solid #d5dbe4; border-radius: 8px; padding: 20px; }
		label { display: block; font-weight: 600; margin: 14px 0 4px; }
		.hint { font-weight: 400; color: #5b6676; font-size: 0.875rem; }
		input[type=text], input[type=password] { width: 100%; box-sizing: border-box; padding: 8px 10px; border: 1px solid #b6bfcc; border-radius: 6px; font: inherit; }
		button { font: inherit; margin-top: 20px; padding: 9px 16px; border-radius: 6px; border: 1px solid #1f6feb; background: #1f6feb; color: #fff; cursor: pointer; }
		button:focus-visible, input:focus-visible { outline: 3px solid #f0a000; outline-offset: 1px; }
		.notice { border-radius: 6px; padding: 10px 14px; margin: 16px 0; }
		.notice.error { background: #fde8e8; border: 1px solid #e5a3a3; }
		.notice.success { background: #e5f6ea; border: 1px solid #9fd3ae; }
		.scroll { overflow-x: auto; }
		table { border-collapse: collapse; width: 100%; background: #fff; }
		th, td { text-align: left; vertical-align: top; padding: 7px 10px; border: 1px solid #d5dbe4; }
		thead th { background: #e8ecf2; }
		td.status { font-weight: 700; white-space: nowrap; }
		td.PASS { color: #17703a; } td.FAIL { color: #b3261e; } td.SKIP { color: #6b5a00; }
	</style>
</head>
<body>
<main>
<cfoutput>
	<h1>Telegram.cfc live tests</h1>
	<p class="lead">Runs the component against the real Telegram Bot API on #encodeForHTML( engine )#. It sends about 20 messages to the chat below, so use one you do not mind filling up. Allow up to a minute.</p>

	<cfif len( fatal )>
		<div class="notice error" role="alert">#encodeForHTML( fatal )#</div>
	</cfif>
	<cfif ran && !len( fatal )>
		<cfif request.failed eq 0>
			<div class="notice success" role="status">All #arrayLen( request.rows )# rows passed or were skipped. Now check the chat on your phone against the "What to look for" column.</div>
		<cfelse>
			<div class="notice error" role="alert">#request.failed# of #arrayLen( request.rows )# rows failed.</div>
		</cfif>
	</cfif>

	<form method="post" action="live.cfm<cfif len( trim( url.apiBaseUrl ) )>?apiBaseUrl=#encodeForURL( trim( url.apiBaseUrl ) )#</cfif>" autocomplete="off">
		<label for="botToken">Bot token <span class="hint"><cfif len( envToken )>- leave blank to use the TELEGRAM_BOT_TOKEN environment variable</cfif></span></label>
		<input type="password" id="botToken" name="botToken" value="#encodeForHTML( form.botToken )#" autocomplete="off" spellcheck="false">

		<label for="chatId">Chat ID <span class="hint"><cfif len( envChatId )>- leave blank to use the TELEGRAM_CHAT_ID environment variable</cfif></span></label>
		<input type="text" id="chatId" name="chatId" value="#encodeForHTML( form.chatId )#" spellcheck="false">

		<label for="photoUrl">Photo URL <span class="hint">- a public image, 5 MB or less, for the "photo by URL" test. Leave blank to skip that test.</span></label>
		<input type="text" id="photoUrl" name="photoUrl" value="#encodeForHTML( form.photoUrl )#" spellcheck="false">

		<button type="submit" name="run" value="1">Run live tests</button>
	</form>

	<cfif arrayLen( request.rows )>
		<h2>Results</h2>
		<div class="scroll">
			<table>
				<thead>
					<tr><th scope="col">Test</th><th scope="col">Result</th><th scope="col">Telegram said</th><th scope="col">What to look for</th></tr>
				</thead>
				<tbody>
					<cfloop array="#request.rows#" index="row">
						<tr>
							<th scope="row">#encodeForHTML( row.name )#</th>
							<td class="status #row.status#">#row.status#</td>
							<td>#encodeForHTML( row.detail )#</td>
							<td>#encodeForHTML( row.note )#</td>
						</tr>
					</cfloop>
				</tbody>
			</table>
		</div>
	</cfif>
</cfoutput>
</main>
</body>
</html>
