#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/lib";

use CGI;
use Todo::Auth;
use Todo::DB;
use Todo::Router;
use Todo::Todos;
use Todo::View;

my $cgi = CGI->new;
my $db  = Todo::DB->new(base_dir => $FindBin::Bin);
$db->init_schema;

my $auth  = Todo::Auth->new(db => $db);
my $todos = Todo::Todos->new(db => $db);
my $view  = Todo::View->new;

my $router = Todo::Router->new(
    cgi   => $cgi,
    db    => $db,
    auth  => $auth,
    todos => $todos,
    view  => $view,
);

$router->dispatch;
