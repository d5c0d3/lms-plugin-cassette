#!/usr/bin/perl
# Cassette/Heard.pm on recorded or simulated frames: JSON files [[s, mV, dB], ...]; one JSON line of results per file.
#   perl tools/test_heard.pl FILE.json ...
use strict;
use FindBin;
use JSON::PP;
use Time::HiRes qw(clock_gettime CLOCK_PROCESS_CPUTIME_ID);
sub cpu { clock_gettime(CLOCK_PROCESS_CPUTIME_ID) }            # other programs do not count
require "$FindBin::Bin/../Cassette/Heard.pm";
for my $file (@ARGV) {
	open my $h, '<', $file or die "$file: $!";
	my $job = Plugins::Cassette::Heard->new( decode_json( do { local $/; <$h> } ) );
	my ( $all, $worst, $more, $where ) = ( 0, 0, 1 );
	while ($more) {
		my ( $t, $name ) = ( cpu(), $job->{todo}[0] );
		$more = $job->step(0.005);
		$t    = cpu() - $t;
		$all += $t;
		( $worst, $where ) = ( $t, $name ) if $t > $worst;
	}
	print encode_json( { file => $file, beats => $job->{beats}, map( { $_ => $job->{$_} + 0 } qw(fit first lean) ), secs => $all, worst => $worst, where => $where } ), "\n";
}
