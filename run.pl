#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use IO::Socket::INET;
use IPC::Open3;
use Symbol qw(gensym);

my $host = $ENV{HOST} || '127.0.0.1';
my $port = $ENV{PORT} || shift(@ARGV) || 8080;

my $server = IO::Socket::INET->new(
    LocalAddr => $host,
    LocalPort => $port,
    Proto     => 'tcp',
    Listen    => 10,
    ReuseAddr => 1,
) or die "Unable to start server on $host:$port: $!\n";

print "Legacy Perl todo app running at http://$host:$port/\n";
print "Press Ctrl+C to stop.\n";

while (my $client = $server->accept) {
    $client->autoflush(1);
    eval { handle_client($client) };
    if ($@) {
        print $client "HTTP/1.1 500 Internal Server Error\r\n";
        print $client "Content-Type: text/plain; charset=utf-8\r\n\r\n";
        print $client "Server error\n";
    }
    close $client;
}

sub handle_client {
    my ($client) = @_;
    my $request_line = <$client>;
    return unless defined $request_line;
    $request_line =~ s/\r?\n\z//;

    my ($method, $target) = $request_line =~ m{\A([A-Z]+)\s+(\S+)\s+HTTP/\d+(?:\.\d+)?\z};
    return send_plain($client, 400, 'Bad Request', 'Bad request') unless $method;

    my %headers;
    while (my $line = <$client>) {
        $line =~ s/\r?\n\z//;
        last if $line eq '';
        my ($name, $value) = split /:\s*/, $line, 2;
        $headers{lc $name} = defined $value ? $value : '' if defined $name;
    }

    my $body = '';
    my $content_length = $headers{'content-length'} || 0;
    read($client, $body, $content_length) if $content_length;

    my ($path, $query) = split /\?/, $target, 2;
    $query = '' unless defined $query;

    if ($path eq '/') {
        return send_redirect($client, '/todo.cgi');
    }
    return send_plain($client, 404, 'Not Found', 'Not found') unless $path eq '/todo.cgi';

    my ($status, $reason, $headers_out, $body_out) = run_cgi(
        method       => $method,
        query        => $query,
        content_type => $headers{'content-type'} || '',
        body         => $body,
        cookie       => $headers{'cookie'} || '',
        host         => $headers{'host'} || "$host:$port",
    );

    print $client "HTTP/1.1 $status $reason\r\n";
    for my $header (@$headers_out) {
        print $client "$header\r\n";
    }
    print $client "Content-Length: " . length($body_out) . "\r\n";
    print $client "Connection: close\r\n\r\n";
    print $client $body_out;
}

sub run_cgi {
    my (%args) = @_;
    my $err = gensym;
    my %env = (
        %ENV,
        GATEWAY_INTERFACE => 'CGI/1.1',
        REQUEST_METHOD    => $args{method},
        SCRIPT_NAME       => '/todo.cgi',
        QUERY_STRING      => $args{query},
        CONTENT_TYPE      => $args{content_type},
        CONTENT_LENGTH    => length($args{body}),
        HTTP_COOKIE       => $args{cookie},
        HTTP_HOST         => $args{host},
        SERVER_NAME       => $host,
        SERVER_PORT       => $port,
        SERVER_PROTOCOL   => 'HTTP/1.1',
    );

    local %ENV = %env;
    my $pid = open3(my $in, my $out, $err, $^X, "$FindBin::Bin/todo.cgi");
    print {$in} $args{body};
    close $in;

    local $/;
    my $raw = <$out> || '';
    my $stderr = <$err> || '';
    waitpid($pid, 0);

    if ($? != 0) {
        return (500, 'Internal Server Error', ['Content-Type: text/plain; charset=utf-8'], $stderr || 'CGI failed');
    }

    my ($raw_headers, $body) = split /\r?\n\r?\n/, $raw, 2;
    $body = '' unless defined $body;

    my $status = 200;
    my $reason = 'OK';
    my @headers;
    for my $line (split /\r?\n/, $raw_headers || '') {
        if ($line =~ /\AStatus:\s*(\d{3})\s*(.*)\z/i) {
            ($status, $reason) = ($1, $2 || http_reason($1));
        }
        else {
            push @headers, $line;
        }
    }

    return ($status, $reason, \@headers, $body);
}

sub send_redirect {
    my ($client, $location) = @_;
    print $client "HTTP/1.1 302 Found\r\n";
    print $client "Location: $location\r\n";
    print $client "Content-Length: 0\r\n";
    print $client "Connection: close\r\n\r\n";
}

sub send_plain {
    my ($client, $status, $reason, $body) = @_;
    print $client "HTTP/1.1 $status $reason\r\n";
    print $client "Content-Type: text/plain; charset=utf-8\r\n";
    print $client "Content-Length: " . length($body) . "\r\n";
    print $client "Connection: close\r\n\r\n";
    print $client $body;
}

sub http_reason {
    my ($status) = @_;
    return {
        200 => 'OK',
        303 => 'See Other',
        400 => 'Bad Request',
        404 => 'Not Found',
        500 => 'Internal Server Error',
    }->{$status} || 'OK';
}
