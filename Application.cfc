/**
 * Application.cfc for the demo page and the tests. Telegram.cfc itself does
 * not need it: copy Telegram.cfc into any application and use it there.
 */
component output="false" {

	variables.projectRoot = getDirectoryFromPath( getCurrentTemplatePath() );

	this.name = "TelegramCfc_" & hash( variables.projectRoot );
	this.sessionManagement = false;

	this.mappings = structNew();
	this.mappings[ "/telegram" ] = variables.projectRoot;

	public boolean function onRequestStart( required string targetPage ) {
		request.projectRoot = variables.projectRoot;
		return true;
	}

}
