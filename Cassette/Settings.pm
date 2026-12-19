package Plugins::Cassette::Settings;

# Two pages:
# - plugins/Cassette/index.html, the settings page itself, made for a phone.
#   It needs no player in its address, so it can sit on a home screen.
# - an entry among the player settings (in Material: Extra settings), shown
#   only for players with the applet. It holds nothing but a link to the page.

use strict;

use base qw(Slim::Web::Settings);

use Slim::Web::HTTP;
use Slim::Web::Pages;

use constant PAGE => 'plugins/Cassette/index.html';

sub new {
	my $class = shift;

	Slim::Web::Pages->addPageFunction( PAGE, sub {
		my ( $client, $params ) = @_;
		return Slim::Web::HTTP::filltemplatefile( PAGE, $params );
	} );

	return $class->SUPER::new(@_);
}

sub name { 'PLUGIN_CASSETTE_NAME' }

sub page { 'plugins/Cassette/settings/player.html' }

sub needsClient { 1 }

sub validFor {
	my ( $class, $client ) = @_;

	return $client && Plugins::Cassette::Plugin::hasApplet( $client->id ) ? 1 : 0;
}

1;
