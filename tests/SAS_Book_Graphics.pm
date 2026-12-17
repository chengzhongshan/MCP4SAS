package SAS_Book_Graphics;
use strict;
use warnings;
use Exporter 'import';
our @EXPORT_OK = qw(read_figures has_figure_text);

sub read_figures {
    my ($html, $marker) = @_;
    my (%figures, $id);
    while ($html =~ /\Q$marker\E=([\w.]+)|(<svg\b[^>]*>.*?<\/svg>)|(<img\b[^>]*>)/gsi) {
        if (defined $1) {
            $id = $1;
            next;
        }
        next unless defined $id;
        my ($svg, $img) = ($2, $3);
        if (defined $svg && $svg =~ /<(?:path|polyline|polygon|line|circle|rect)\b/i) {
            my @labels = $svg =~ m{<text\b[^>]*>(.*?)</text>}gsi;
            for my $label (@labels) {
                $label =~ s/<[^>]+>//g;
                $label =~ s/&#x([0-9a-f]+);/chr(hex($1))/ige;
                $label =~ s/&#(\d+);/chr($1)/ge;
                $label =~ s/^\s+|\s+$//g;
            }
            my ($description) = $svg =~ m{<desc\b[^>]*>([^<]*)</desc>}i;
            push @{$figures{$id}}, {type => 'svg', labels => [grep { length } @labels], description => $description};
        } elsif (defined $img && $img =~ /\bsrc\s*=\s*["']data:image\/png;base64,iVBORw0KGgo[A-Za-z0-9+\/=]+/i) {
            push @{$figures{$id}}, {type => 'png', labels => []};
        }
    }
    return \%figures;
}

sub has_figure_text {
    my ($figures, $expected) = @_;
    my $target = lc $expected;
    $target =~ s/[^a-z0-9]+//g;
    for my $figure (@$figures) {
        my $text = lc join '', @{$figure->{labels}};
        $text =~ s/[^a-z0-9]+//g;
        return 1 if index($text, $target) >= 0;
    }
    return 0;
}

1;
