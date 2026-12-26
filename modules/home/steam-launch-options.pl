#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP qw(decode_json);
use File::Temp qw(tempfile);
use File::Basename qw(dirname);
use File::Spec;

# Usage: steam-launch-options.pl <options.json> [localconfig.vdf ...]
# The JSON file maps Steam app ids (strings) to launch option strings.
# When no files are passed, every account's localconfig.vdf under the
# usual Steam userdata locations is updated.

my $json_file = shift @ARGV or die "usage: $0 <options.json> [localconfig ...]\n";
open my $jf, '<', $json_file or die "cannot read $json_file: $!\n";
local $/;
my $json = <$jf>;
close $jf;
my $options = decode_json($json);
die "options.json must be a JSON object\n" unless ref($options) eq 'HASH';

my @files = @ARGV;
if (!@files) {
    my @globs = (
        "$ENV{HOME}/.local/share/Steam/userdata/*/config/localconfig.vdf",
        "$ENV{HOME}/.steam/steam/userdata/*/config/localconfig.vdf",
    );
    my %seen;
    for my $pattern (@globs) {
        for my $file (glob $pattern) {
            my $key = File::Spec->rel2abs($file);
            push @files, $file unless $seen{$key}++;
        }
    }
}

sub unescape_vdf {
    my ($s) = @_;
    $s =~ s/\\(.)/$1 eq 'n' ? "\n" : $1 eq 't' ? "\t" : $1/ge;
    return $s;
}

sub escape_vdf {
    my ($s) = @_;
    $s =~ s/\\/\\\\/g;
    $s =~ s/"/\\"/g;
    $s =~ s/\n/\\n/g;
    $s =~ s/\r/\\r/g;
    $s =~ s/\t/\\t/g;
    return $s;
}

sub parse_vdf {
    my ($text) = @_;
    my $len = length($text);
    my $pos = 0;
    my $root = {type => 'root', children => []};
    my @stack = ($root);

    my $skip_ws = sub {
        while ($pos < $len) {
            my $c = substr($text, $pos, 1);
            if ($c =~ /\s/) {
                $pos++;
            } elsif (substr($text, $pos, 2) eq '//') {
                my $nl = index($text, "\n", $pos);
                $pos = $nl < 0 ? $len : $nl + 1;
            } elsif (substr($text, $pos, 2) eq '/*') {
                my $end = index($text, '*/', $pos + 2);
                $pos = $end < 0 ? $len : $end + 2;
            } else {
                last;
            }
        }
    };

    my $parse_quoted = sub {
        die "expected quote at offset $pos\n" unless substr($text, $pos, 1) eq '"';
        my $start = $pos;
        $pos++;
        my $raw = '';
        while ($pos < $len) {
            my $c = substr($text, $pos, 1);
            if ($c eq '\\') {
                die "unterminated escape at offset $pos\n" if $pos + 1 >= $len;
                $raw .= substr($text, $pos, 2);
                $pos += 2;
            } elsif ($c eq '"') {
                $pos++;
                return ($raw, $start, $pos);
            } else {
                $raw .= $c;
                $pos++;
            }
        }
        die "unterminated string starting at offset $start\n";
    };

    while (1) {
        $skip_ws->();
        last if $pos >= $len;
        my $c = substr($text, $pos, 1);
        if ($c eq '}') {
            my $close_start = $pos;
            die "unmatched } at offset $pos\n" if @stack == 1;
            my $block = pop @stack;
            $block->{close_start} = $close_start;
            $pos++;
            next;
        }
        die "unexpected character '$c' at offset $pos\n" unless $c eq '"';
        my ($key, $ks, $ke) = $parse_quoted->();
        $skip_ws->();
        die "unexpected end after key $key\n" if $pos >= $len;
        my $next = substr($text, $pos, 1);
        if ($next eq '{') {
            my $open_start = $pos;
            $pos++;
            my $block = {
                type => 'block',
                key => $key,
                key_start => $ks,
                key_end => $ke,
                open_start => $open_start,
                children => [],
            };
            push @{$stack[-1]{children}}, $block;
            push @stack, $block;
        } elsif ($next eq '"') {
            my ($val, $vs, $ve) = $parse_quoted->();
            my $leaf = {
                type => 'value',
                key => $key,
                key_start => $ks,
                key_end => $ke,
                value => $val,
                value_start => $vs,
                value_end => $ve,
            };
            push @{$stack[-1]{children}}, $leaf;
        } else {
            die "unexpected character '$next' after key $key at offset $pos\n";
        }
    }
    die "unclosed block\n" if @stack != 1;
    return $root;
}

sub child_block {
    my ($block, $key) = @_;
    for my $c (@{$block->{children}}) {
        return $c if $c->{type} eq 'block' && $c->{key} eq $key;
    }
    return undef;
}

sub child_value {
    my ($block, $key) = @_;
    for my $c (@{$block->{children}}) {
        return $c if $c->{type} eq 'value' && $c->{key} eq $key;
    }
    return undef;
}

sub line_start_at {
    my ($text, $pos) = @_;
    my $nl = rindex($text, "\n", $pos - 1);
    return $nl < 0 ? 0 : $nl + 1;
}

sub block_child_indent {
    my ($text, $block) = @_;
    for my $c (@{$block->{children}}) {
        my $start = line_start_at($text, $c->{key_start});
        my $prefix = substr($text, $start, $c->{key_start} - $start);
        return $prefix if $prefix =~ /^\s*$/;
    }
    my $close_indent = substr($text, line_start_at($text, $block->{close_start}), $block->{close_start} - line_start_at($text, $block->{close_start}));
    return $close_indent . "\t";
}

sub add_edit {
    my ($edits, $start, $end, $replacement) = @_;
    push @$edits, {start => $start, end => $end, replacement => $replacement};
}

sub patch_text {
    my ($text, $options) = @_;
    my $root = parse_vdf($text);
    my $store = child_block($root, 'UserLocalConfigStore');
    if (!$store) {
        warn "no UserLocalConfigStore block; skipping file\n";
        return $text;
    }
    my $software = child_block($store, 'Software');
    if (!$software) {
        warn "no Software block; skipping file\n";
        return $text;
    }
    my $valve = child_block($software, 'Valve');
    if (!$valve) {
        warn "no Valve block; skipping file\n";
        return $text;
    }
    my $steam = child_block($valve, 'Steam');
    if (!$steam) {
        warn "no Steam block; skipping file\n";
        return $text;
    }
    my $apps = child_block($steam, 'apps');
    if (!$apps) {
        warn "no Software/Valve/Steam/apps block; skipping file\n";
        return $text;
    }

    my @edits;
    for my $appid (sort keys %$options) {
        my $desired = $options->{$appid};
        my $app = child_block($apps, $appid);
        if (!$app) {
            my $indent = block_child_indent($text, $apps);
            my $close_start = $apps->{close_start};
            my $insert_at = line_start_at($text, $close_start);
            my $before = substr($text, $insert_at, $close_start - $insert_at);
            die "apps closing brace is not on its own line\n" unless $before =~ /^\s*$/;
            my $escaped = escape_vdf($desired);
            my $snippet =
                $indent . '"' . $appid . '"' . "\n" .
                $indent . "{\n" .
                $indent . "\t" . '"LaunchOptions"' . "\t\t" . '"' . $escaped . '"' . "\n" .
                $indent . "}\n";
            add_edit(\@edits, $insert_at, $insert_at, $snippet);
            next;
        }
        my $leaf = child_value($app, 'LaunchOptions');
        if ($leaf) {
            my $current = unescape_vdf($leaf->{value});
            next if $current eq $desired;
            add_edit(
                \@edits,
                $leaf->{value_start},
                $leaf->{value_end},
                '"' . escape_vdf($desired) . '"'
            );
        } else {
            my $indent = block_child_indent($text, $app);
            my $close_start = $app->{close_start};
            my $insert_at = line_start_at($text, $close_start);
            my $before = substr($text, $insert_at, $close_start - $insert_at);
            die "app closing brace is not on its own line\n" unless $before =~ /^\s*$/;
            my $snippet =
                $indent . '"LaunchOptions"' . "\t\t" . '"' . escape_vdf($desired) . '"' . "\n";
            add_edit(\@edits, $insert_at, $insert_at, $snippet);
        }
    }

    for my $edit (sort {$b->{start} <=> $a->{start}} @edits) {
        substr($text, $edit->{start}, $edit->{end} - $edit->{start}) = $edit->{replacement};
    }
    return $text;
}

my $failed = 0;
for my $file (@files) {
    next unless -f $file;
    open my $fh, '<:raw', $file or do {
        warn "steam-launch-options: cannot read $file: $!\n";
        $failed = 1;
        next;
    };
    local $/;
    my $text = <$fh>;
    close $fh;
    my $patched = eval { patch_text($text, $options) };
    if ($@) {
        warn "steam-launch-options: $file: $@";
        $failed = 1;
        next;
    }
    next if $patched eq $text;
    my ($tmpfh, $tmpname) = tempfile('.localconfig.vdf.XXXXXX', DIR => dirname($file), UNLINK => 0);
    binmode $tmpfh;
    print {$tmpfh} $patched or die "cannot write $tmpname: $!\n";
    close $tmpfh or die "cannot close $tmpname: $!\n";
    my @st = stat($file);
    chmod $st[2] & 07777, $tmpname;
    rename $tmpname, $file or die "cannot replace $file: $!\n";
    print STDERR "steam-launch-options: updated $file\n";
}
exit($failed ? 1 : 0);
