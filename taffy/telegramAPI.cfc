component extends="taffy.core.resource" taffy_uri="/telegramAPI" {

	/*
		Sends a Telegram notification. Post as a form (multipart/form-data when uploading).

		key        required. Selects the bot and chat.
		message    text. Optional when an image, an image URL, or a file is sent.
		imageUrl   public http(s) address of an image. Telegram downloads it itself.
		image      uploaded image, sent as a photo.
		file       uploaded file, sent as a document.
		parseMode  HTML, MarkdownV2, or Markdown. Applies to the message or caption.
		silent     1 to deliver without a notification sound.

		The message becomes the caption of the first image or file when it is 1,024
		characters or less. Longer text goes out first as its own message. Uploads are
		received into a temp directory that is deleted after sending.
	*/
	public function post(
		required string key=""
		,string message=""
		,string imageUrl=""
		,string image=""
		,string file=""
		,string parseMode=""
		,string silent="0"
	) output=false hint="I send a Telegram message, image, and/or file"{

		local.config = [:];

		if (arguments.key eq "API_KEY_FOR_THIS_RECIPIENT"){
			local.config = [
				"botToken": "abc123"
				,"defaultChatId": "abc123"
			];
		}

		if (!structCount(local.config)){
			return noData().withStatus(403, "Forbidden").withHeaders({"X-FAIL-MESSAGE"="Invalid key"});
		}

		local.imageUrl = trim(arguments.imageUrl);
		if (len(local.imageUrl) && !reFindNoCase("^https?://", local.imageUrl)){
			return representationOf(failure("imageUrl has to start with http:// or https://")).withStatus(400).noCache();
		}

		local.telegram = new telegram(argumentCollection=local.config);
		local.silent = (arguments.silent eq 1 || arguments.silent eq "true");
		local.calls = [];
		local.problem = "";

		local.uploadDir = getTempDirectory() & "tgapi-" & lCase(replace(createUUID(), "-", "", "all"));
		directoryCreate(local.uploadDir);
		try {
			local.imageUpload = receiveUpload(local.uploadDir, "image");
			local.fileAttachment = receiveUpload(local.uploadDir, "file");
			local.queue = [];
			if (local.imageUpload.received){
				arrayAppend(local.queue, ["method": "sendPhoto", "file": local.imageUpload.path, "fileName": local.imageUpload.name]);
			}
			if (len(local.imageUrl)){
				arrayAppend(local.queue, ["method": "sendPhoto", "file": local.imageUrl, "fileName": ""]);
			}
			if (local.fileAttachment.received){
				arrayAppend(local.queue, ["method": "sendDocument", "file": local.fileAttachment.path, "fileName": local.fileAttachment.name]);
			}

			if (len(local.imageUpload.error)){
				local.problem = "The image could not be received: " & local.imageUpload.error;
			} else if (len(local.fileAttachment.error)){
				local.problem = "The file could not be received: " & local.fileAttachment.error;
			} else if (!arrayLen(local.queue) && !len(trim(arguments.message))){
				local.problem = "Nothing to send. Post a message, imageUrl, image, or file.";
			} else {
				local.captionPending = (len(trim(arguments.message)) gt 0);
				local.failed = false;

				if (local.captionPending && (!arrayLen(local.queue) || len(arguments.message) gt 1024)){
					local.sent = local.telegram.sendMessage(text=arguments.message, parseMode=arguments.parseMode, silent=local.silent);
					arrayAppend(local.calls, summarize("sendMessage", local.sent));
					local.failed = !local.sent.ok;
					local.captionPending = false;
				}

				for (local.item in local.queue){
					if (local.failed){
						break;
					}
					local.mediaArgs = [
						"file": local.item.file
						,"fileName": local.item.fileName
						,"caption": local.captionPending ? arguments.message : ""
						,"parseMode": local.captionPending ? arguments.parseMode : ""
						,"silent": local.silent
					];
					local.captionPending = false;
					if (local.item.method eq "sendPhoto"){
						local.sent = local.telegram.sendPhoto(argumentCollection=local.mediaArgs);
					} else {
						local.sent = local.telegram.sendDocument(argumentCollection=local.mediaArgs);
					}
					arrayAppend(local.calls, summarize(local.item.method, local.sent));
					local.failed = !local.sent.ok;
				}
			}
		} catch (any e){
			local.problem = "Sending failed: " & e.message;
		}
		removeQuietly(local.uploadDir);

		if (len(local.problem)){
			return representationOf(failure(local.problem, local.calls)).withStatus(400).noCache();
		}

		// "ok" is true only when every call was delivered. On failure, "description" is Telegram's reason.
		local.last = local.calls[arrayLen(local.calls)];
		local.response = [
			"ok": javacast("boolean", local.last.ok)
			,"description": local.last.ok ? "" : local.last.method & ": " & local.last.description
			,"calls": local.calls
		];

		return representationOf(local.response).withStatus(200).noCache();
	}

	// Receives one uploaded form field into the directory. A field that was not posted is not an error.
	private struct function receiveUpload(required string directory, required string fieldName) output=false {
		local.info = ["received": false, "path": "", "name": "", "error": ""];
		if (!structKeyExists(form, arguments.fieldName) || !len(form[arguments.fieldName])){
			return local.info;
		}
		try {
			local.uploaded = fileUpload(arguments.directory, arguments.fieldName, "", "makeunique");
			if (!len(local.uploaded.clientFile)){
				return local.info;
			}
			if (val(local.uploaded.fileSize) eq 0){
				local.info.error = local.uploaded.clientFile & " is empty.";
				return local.info;
			}
			local.info.received = true;
			local.info.path = local.uploaded.serverDirectory & "/" & local.uploaded.serverFile;
			local.info.name = local.uploaded.clientFile;
		} catch (any e){
			local.info.error = e.message;
		}
		return local.info;
	}

	// The part of a Telegram.cfc result worth returning to the caller.
	private struct function summarize(required string method, required struct result) output=false {
		return [
			"method": arguments.method
			,"ok": javacast("boolean", arguments.result.ok)
			,"statusCode": arguments.result.statusCode
			,"errorCode": arguments.result.errorCode
			,"description": arguments.result.description
		];
	}

	private struct function failure(required string description, array calls=[]) output=false {
		return [
			"ok": javacast("boolean", 0)
			,"description": arguments.description
			,"calls": arguments.calls
		];
	}

	private void function removeQuietly(required string directory) output=false {
		try {
			if (directoryExists(arguments.directory)){
				directoryDelete(arguments.directory, true);
			}
		} catch (any ignored){}
	}

}
