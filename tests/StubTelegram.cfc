/**
 * Test double for Telegram.cfc. Replaces the HTTP request with a recorder so
 * the tests never contact Telegram.
 */
component extends="telegram.Telegram" output="false" {

	variables.calls = [];
	variables.queue = [];

	/**
	 * Queues a canned response for the next request. With nothing queued, a
	 * request gets a successful sendMessage-style reply.
	 */
	public void function queueResponse( required numeric statusCode, required string body, string error="" ) {
		arrayAppend( variables.queue, [
			"statusCode": javacast( "int", arguments.statusCode ),
			"body": arguments.body,
			"error": arguments.error
		] );
	}

	public array function getCalls() {
		return variables.calls;
	}

	private struct function sendRequest( required string apiMethod, required struct fields, struct files=structNew() ) {
		// Record what each file looked like at the moment of the request,
		// because apiUpload() deletes the staged copy right afterwards.
		local.files = structNew();
		for ( local.fileField in arguments.files ) {
			local.path = arguments.files[ local.fileField ];
			local.files[ local.fileField ] = [
				"path": local.path,
				"name": listLast( local.path, "/\" ),
				"existed": fileExists( local.path ),
				"content": fileExists( local.path ) ? fileRead( local.path ) : ""
			];
		}
		arrayAppend( variables.calls, [
			"apiMethod": arguments.apiMethod,
			"fields": duplicate( arguments.fields ),
			"files": local.files
		] );
		if ( arrayLen( variables.queue ) ) {
			local.next = variables.queue[ 1 ];
			arrayDeleteAt( variables.queue, 1 );
			return local.next;
		}
		return [
			"statusCode": javacast( "int", 200 ),
			"body": '{"ok":true,"result":{"message_id":' & arrayLen( variables.calls ) & ',"chat":{"id":1}}}',
			"error": ""
		];
	}

}
