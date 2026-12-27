package Plugins::Cassette::Heard;

# The beats of a song from how loud it was while it played (Spotify songs: there is no file to scan). The same steps as
# the BoomBox repo's tools/pico/heard_check.py (curve, search) and heard_ones.py, which compares both.
#
#   my $job = Plugins::Cassette::Heard->new( \@frames );    # [ s, mV, bass less treble in dB ], about 21 a second
#   1 while $job->step(0.005);                              # works for about 5 ms, true: more to do
#   $job->{beats}  s from the song's start;  $job->{fit}  0..1, how well the detector's hits sit on them
#   $job->{first}  0 or 1: beats 1 and 3 are those with this index, every second one on;  $job->{lean}  how clearly, 0..1
#
# In small steps because Lyrion does everything in one process: a long calculation would stop the music.

use strict;

use List::Util qw(max min sum);
use Time::HiRes;

use constant {
	STEP     => 0.01,      # s, finer than the frames
	NOISE_MV => 50,
	LAG_MIN  => 37,        # 160 BPM is 37.5 steps
	LAG_MAX  => 601,       # 8 beats at 80 BPM
	PART     => 2000,      # points a call
	FRAMES   => 200,       # frames a call
	PI2      => 6.28318530717959,
};

sub new {
	my ( $class, $frames ) = @_;
	return bless { f => $frames, todo => [ qw(_rises _envelope _scale _lags _tempo _path _back _hits _ones) ], k => 0 }, $class;
}

sub step {
	my ( $self, $secs ) = @_;
	my $end = Time::HiRes::time() + $secs;
	while ( my $name = $self->{todo}[0] ) {
		if ( $self->$name() ) {
			shift @{ $self->{todo} };
			$self->{k} = 0;
		}
		return 1 if @{ $self->{todo} } && Time::HiRes::time() >= $end;
	}
	return 0;
}

sub _db { 20 * log( $_[0] ) / log(10) }

# The level's rises from frame to frame
sub _rises {
	my $self = shift;
	my $f    = $self->{f};
	my $from = 5 * FRAMES * $self->{k}++;
	for ( @$f[ $from .. min( $from + 5 * FRAMES, scalar @$f ) - 1 ] ) {
		my $db   = _db( max( $_->[1], NOISE_MV ) );
		my $prev = $self->{prev};
		push @{ $self->{on} }, defined $prev && $db > $prev ? $db - $prev : 0;
		$self->{prev} = $db;
	}
	return 0 if $from + 5 * FRAMES < @$f;
	$self->{n} = int( $f->[-1][0] / STEP + 0.999999 );
	$self->{i} = 0;
	return 1;
}

# and in straight lines between the frames, PART points a call
sub _envelope {
	my $self = shift;
	my ( $f, $on, $i, $n ) = @$self{qw(f on i n)};
	my $from = PART * $self->{k}++;
	for my $k ( $from .. min( $from + PART, $n ) - 1 ) {
		my $t = $k * STEP;
		$i++ while $i < $#$f && $f->[ $i + 1 ][0] <= $t;
		my ( $a, $b ) = ( $f->[$i][0], $f->[ min( $i + 1, $#$f ) ][0] );
		my $v = $t <= $a || $b <= $a ? $on->[$i] : $on->[$i] + ( $on->[ $i + 1 ] - $on->[$i] ) * ( $t - $a ) / ( $b - $a );
		push @{ $self->{e} }, $v;
		$self->{sum} += $v;
		$self->{sq}  += $v * $v;
	}
	$self->{i} = $i;
	return $from + PART >= $n;
}

sub _scale {
	my $self = shift;
	my ( $e, $n ) = @$self{qw(e n)};
	my $mean = $self->{sum} / $n;
	my $dev  = sqrt( max( 0, $self->{sq} / $n - $mean * $mean ) ) + 1e-9;
	my $from = PART * $self->{k}++;
	for my $k ( $from .. min( $from + PART, $n ) - 1 ) {
		$self->{z}[$k] = ( $e->[$k] - $mean ) / $dev;
		$e->[$k] /= $dev;
	}
	return $from + PART >= $n;
}

# How well the song fits itself, shifted
sub _lags {
	my $self = shift;
	my $L    = $self->{L} ||= LAG_MIN;
	my $z    = $self->{z};
	my $from = PART * $self->{k}++;
	my $s    = 0;
	$s += $z->[$_] * $z->[ $_ + $L ] for $from .. min( $from + PART, @$z - $L ) - 1;
	$self->{ac}[$L] += $s;
	return 0 if $from + PART < @$z - $L;
	$self->{k} = 0;
	return ++$self->{L} > LAG_MAX;
}

# One tempo for the song: 1 .. 8 beats must fit; 80-160 BPM, prefers 120
sub _tempo {
	my $self = shift;
	my ( $ac, $best ) = ( $self->{ac} );
	for my $i ( 0 .. 375 ) {
		my ( $P, $v ) = ( 37.5 + $i / 10, 0 );
		for my $m ( 1 .. 8 ) {
			my $x = $P * $m;
			my $a = int $x;
			$v += $ac->[$a] + ( $x - $a ) * ( $ac->[ $a + 1 ] - $ac->[$a] );
		}
		$v *= exp( -0.5 * ( log( 6000 / $P / 120 ) / log(2) / 0.6 )**2 ) / 8;
		( $best, $self->{P} ) = ( $v, $P ) if !defined $best || $v > $best;
	}
	my $P = $self->{P};
	$self->{lo}    = int( $P / 2 + 0.5 );
	$self->{cost}  = [ map { -100 * log( $_ / $P )**2 } $self->{lo} .. int( 2 * $P + 0.5 ) ];
	$self->{score} = [ @{ $self->{e} } ];
	return 1;
}

# The best row of beats up to each moment (Ellis 2007), 20 moments a call
sub _path {
	my $self = shift;
	my ( $score, $cost, $lo, $back ) = @$self{qw(score cost lo)};
	my $n = @$score;
	$back = $self->{back} ||= [ (-1) x $n ];
	my $from = $lo + 20 * $self->{k}++;
	for my $k ( $from .. min( $from + 19, $n - 1 ) ) {
		my ( $top, $at ) = ( -1e99, 0 );
		my $p = $k - $lo;
		for my $c ( @$cost[ 0 .. min( $#$cost, $p ) ] ) {
			my $v = $score->[$p] + $c;
			( $top, $at ) = ( $v, $p ) if $v > $top;
			$p--;
		}
		$score->[$k] += $top;
		$back->[$k] = $at;
	}
	return $from + 20 >= $n;
}

sub _back {
	my $self = shift;
	my ( $score, $back, @b ) = @$self{qw(score back)};
	my $k = @$score - int( 2 * $self->{P} );
	for ( $k + 1 .. $#$score ) { $k = $_ if $score->[$_] > $score->[$k] }
	while ( $k >= 0 ) {
		unshift @b, $k * STEP;
		$k = $back->[$k];
	}
	$self->{beats} = \@b;
	delete @$self{qw(on e z ac score back cost)};
	return 1;
}

# The detector's hits, as the lights find them (beat_sim.py, patin), and where they sit between the beats; FRAMES frames a call
sub _hits {
	my $self  = shift;
	my $beats = $self->{beats};               # not $b: sort needs that one
	my $f     = $self->{f};
	my $h     = $self->{h} ||= { peak => 100, prev => -60, last => -9, i => 0, hist => [], gaps => [], c => 0, s => 0, n => 0 };
	my ( $hist, $gaps ) = @$h{qw(hist gaps)};
	my $from  = FRAMES * $self->{k}++;
	for my $x ( @$f[ $from .. min( $from + FRAMES, scalar @$f ) - 1 ] ) {
		my ( $t, $pp ) = @$x;
		$h->{peak} = max( $pp, $h->{peak} * 0.998, 100 );
		my $db  = $pp < NOISE_MV ? -60 : _db( $pp / $h->{peak} );
		my $gap = 0.3;
		if ( @$gaps >= 4 ) {
			my @w = sort { $a <=> $b } @$gaps;
			$gap = max( 0.3, 0.6 * $w[ int( @w / 2 ) ] );
		}
		if (   @$hist >= 10 && $pp >= NOISE_MV && $pp * $pp > 1.3 * sum(@$hist) / @$hist
			&& $t - $h->{last} > $gap && $db - $h->{prev} > 1 )
		{
			if ( $t - $h->{last} < 1.5 ) {
				push @$gaps, $t - $h->{last};
				shift @$gaps if @$gaps > 8;
			}
			$h->{last} = $t;
			my $i = $h->{i};
			$i++ while $i < @$beats && $beats->[$i] <= $t;
			$h->{i} = $i;
			if ( $i > 0 && $i < @$beats ) {
				my $phase = PI2 * ( $t - $beats->[ $i - 1 ] ) / ( $beats->[$i] - $beats->[ $i - 1 ] );
				$h->{c} += cos $phase;
				$h->{s} += sin $phase;
				$h->{n}++;
			}
		}
		push @$hist, $pp * $pp;
		shift @$hist if @$hist > 20;
		$h->{prev} = $db;
	}
	return 0 if $from + FRAMES < @$f;
	$self->{fit} = $h->{n} < 20 ? 0 : sqrt( $h->{c}**2 + $h->{s}**2 ) / $h->{n};
	return 1;
}

# Beats 1 and 3, once for the whole song: the half of the beats with more bass against treble (the bass drum; the snare is
# on 2 and 4). Right for 26 of 27 songs (heard_ones.py). It cannot tell 1 from 3.
sub _ones {
	my $self = shift;
	my ( $f, $b, $i ) = ( $self->{f}, $self->{beats}, $self->{j} || 0 );
	my $from = FRAMES * $self->{k}++;
	for my $x ( @$b[ $from .. min( $from + FRAMES, scalar @$b ) - 1 ] ) {
		$i++ while $i < $#$f && $f->[$i][0] < $x - 0.06;
		my $top = $f->[$i][2];
		for ( my $j = $i + 1 ; $j < @$f && $f->[$j][0] <= $x + 0.06 ; $j++ ) {
			$top = $f->[$j][2] if $f->[$j][2] > $top;
		}
		push @{ $self->{v} }, $top;
	}
	$self->{j} = $i;
	return 0 if $from + FRAMES < @$b;
	my @v = @{ $self->{v} };
	my ( $s, $w ) = ( 0, 1e-9 );
	for my $k ( 1 .. $#v - 1 ) {
		my $d = $v[$k] - ( $v[ $k - 1 ] + $v[ $k + 1 ] ) / 2;
		$s += $k % 2 ? -$d : $d;
		$w += abs $d;
	}
	$self->{first} = $s >= 0 ? 0 : 1;
	$self->{lean}  = abs($s) / $w;
	delete @$self{qw(f v h)};
	return 1;
}

1;
