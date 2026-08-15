package Todo::Router;

use strict;
use warnings;

sub new {
    my ($class, %args) = @_;
    return bless \%args, $class;
}

sub dispatch {
    my ($self) = @_;
    my $cgi = $self->{cgi};

    my @headers;
    my $body;
    eval {
        my $session = $self->{auth}->current_session($cgi);
        my $method = uc($ENV{REQUEST_METHOD} || 'GET');

        if ($method eq 'POST') {
            my ($cookie, $location) = $self->_handle_post($session);
            @headers = _redirect_headers($cgi, $location, $cookie);
        }
        else {
            my $screen = scalar($cgi->param('screen')) || '';
            if (!$session && $screen eq 'signup') {
                $body = $self->{view}->signup_page;
            }
            elsif (!$session) {
                $body = $self->{view}->login_page;
            }
            elsif ($screen eq 'profile') {
                my $profile = $self->{auth}->profile($session->{user_id});
                my $notice = scalar($cgi->param('notice')) || '';
                $body = $self->{view}->profile_page($session, $profile, $notice);
            }
            elsif ($screen eq 'organization') {
                my $lists = $self->{todos}->lists($session->{user_id});
                my $tags = $self->{todos}->tags($session->{user_id});
                $body = $self->{view}->organization_page($session, $lists, $tags);
            }
            elsif ($screen eq 'todo') {
                my $todo = $self->{todos}->get($session->{user_id}, scalar $cgi->param('id'));
                die "Todo was not found.\n" unless $todo;
                my $reminders = $self->{todos}->reminders($session->{user_id}, $todo->{id});
                my $lists = $self->{todos}->lists($session->{user_id});
                my $tags = $self->{todos}->tags($session->{user_id});
                my $notice = scalar($cgi->param('notice')) || '';
                $body = $self->{view}->todo_detail_page($session, $todo, $reminders, $lists, $tags, $notice);
            }
            else {
                my $filter = _filter(scalar $cgi->param('filter'));
                my $list_id = _optional_id(scalar $cgi->param('list_id'));
                my $tag_id = _optional_id(scalar $cgi->param('tag_id'));
                my $todos = $self->{todos}->list(
                    $session->{user_id},
                    $filter,
                    list_id => $list_id,
                    tag_id  => $tag_id,
                );
                my $counts = $self->{todos}->counts($session->{user_id});
                my $reminders = $self->{todos}->pending_reminders($session->{user_id});
                my $lists = $self->{todos}->lists($session->{user_id});
                my $tags = $self->{todos}->tags($session->{user_id});
                $body = $self->{view}->todo_page($session, $todos, $counts, $filter, $reminders, $lists, $tags, $list_id, $tag_id);
            }
            @headers = ($cgi->header(-type => 'text/html; charset=utf-8'));
        }
        1;
    } or do {
        my $error = $@ || 'Unexpected error';
        chomp $error;
        @headers = ($cgi->header(-type => 'text/html; charset=utf-8', -status => '400 Bad Request'));
        $body = $self->{view}->error_page($error);
    };

    print @headers;
    print $body if defined $body;
}

sub _handle_post {
    my ($self, $session) = @_;
    my $cgi = $self->{cgi};
    my $action = scalar($cgi->param('action')) || '';

    if ($action eq 'signup') {
        my $new_session = $self->{auth}->signup(scalar $cgi->param('username'), scalar $cgi->param('password'));
        return ($self->{auth}->session_cookie($cgi, $new_session->{token}), 'todo.cgi');
    }

    if ($action eq 'login') {
        my $new_session = $self->{auth}->login(scalar $cgi->param('username'), scalar $cgi->param('password'));
        return ($self->{auth}->session_cookie($cgi, $new_session->{token}), 'todo.cgi');
    }

    $self->{auth}->require_csrf($cgi, $session);

    if ($action eq 'logout') {
        $self->{auth}->logout($session);
        return ($self->{auth}->expired_session_cookie($cgi), 'todo.cgi');
    }

    die "Please log in first.\n" unless $session;
    my $user_id = $session->{user_id};

    if ($action eq 'add_todo') {
        $self->{todos}->add(
            $user_id,
            scalar $cgi->param('title'),
            scalar $cgi->param('due_at'),
            scalar $cgi->param('list_id'),
        );
    }
    elsif ($action eq 'create_list') {
        $self->{todos}->create_list($user_id, scalar $cgi->param('name'));
        return (undef, 'todo.cgi?screen=organization');
    }
    elsif ($action eq 'delete_list') {
        $self->{todos}->delete_list($user_id, scalar $cgi->param('list_id'));
        return (undef, 'todo.cgi?screen=organization');
    }
    elsif ($action eq 'create_tag') {
        $self->{todos}->create_tag($user_id, scalar $cgi->param('name'));
        return (undef, 'todo.cgi?screen=organization');
    }
    elsif ($action eq 'delete_tag') {
        $self->{todos}->delete_tag($user_id, scalar $cgi->param('tag_id'));
        return (undef, 'todo.cgi?screen=organization');
    }
    elsif ($action eq 'update_profile') {
        $self->{auth}->update_profile(
            $user_id,
            first_name => scalar $cgi->param('first_name'),
            last_name  => scalar $cgi->param('last_name'),
            email      => scalar $cgi->param('email'),
        );
        return (undef, 'todo.cgi?screen=profile&notice=profile');
    }
    elsif ($action eq 'change_password') {
        $self->{auth}->change_password(
            $user_id,
            scalar $cgi->param('current_password'),
            scalar $cgi->param('new_password'),
            scalar $cgi->param('confirm_password'),
        );
        return (undef, 'todo.cgi?screen=profile&notice=password');
    }
    elsif ($action eq 'toggle_todo') {
        $self->{todos}->toggle($user_id, scalar $cgi->param('id'));
    }
    elsif ($action eq 'edit_todo_details') {
        my @tag_ids = $cgi->multi_param('tag_id');
        $self->{todos}->edit_details(
            $user_id,
            scalar $cgi->param('id'),
            scalar $cgi->param('title'),
            scalar $cgi->param('due_at'),
            scalar $cgi->param('list_id'),
            \@tag_ids,
        );
        return (undef, 'todo.cgi?screen=todo&id=' . _id_for_redirect(scalar $cgi->param('id')) . '&notice=updated');
    }
    elsif ($action eq 'edit_todo') {
        $self->{todos}->edit($user_id, scalar $cgi->param('id'), scalar $cgi->param('title'));
    }
    elsif ($action eq 'add_reminder') {
        $self->{todos}->add_reminder($user_id, scalar $cgi->param('id'), scalar $cgi->param('remind_at'));
        return (undef, 'todo.cgi?screen=todo&id=' . _id_for_redirect(scalar $cgi->param('id')));
    }
    elsif ($action eq 'delete_reminder') {
        my $todo_id = _id_for_redirect(scalar $cgi->param('todo_id'));
        $self->{todos}->delete_reminder($user_id, scalar $cgi->param('reminder_id'));
        return (undef, 'todo.cgi?screen=todo&id=' . $todo_id);
    }
    elsif ($action eq 'dismiss_reminder') {
        $self->{todos}->dismiss_reminder($user_id, scalar $cgi->param('reminder_id'));
    }
    elsif ($action eq 'delete_todo') {
        $self->{todos}->delete($user_id, scalar $cgi->param('id'));
    }
    else {
        die "Unknown action.\n";
    }

    return (undef, _todo_list_location($cgi));
}

sub _redirect_headers {
    my ($cgi, $location, $cookie) = @_;
    my %args = (
        -uri    => $location,
        -status => '303 See Other',
    );
    $args{-cookie} = $cookie if defined $cookie;
    return ($cgi->redirect(%args));
}

sub _filter {
    my ($filter) = @_;
    return $filter && $filter =~ /\A(?:all|active|completed)\z/ ? $filter : 'all';
}

sub _optional_id {
    my ($id) = @_;
    return undef unless defined($id) && length($id);
    die "Invalid id.\n" unless $id =~ /\A[1-9][0-9]*\z/;
    return int($id);
}

sub _id_for_redirect {
    my ($id) = @_;
    die "Invalid todo id.\n" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/;
    return int($id);
}

sub _todo_list_location {
    my ($cgi) = @_;
    my @parts = ('filter=' . _filter(scalar $cgi->param('filter')));
    my $list_id = _optional_id(scalar $cgi->param('list_id'));
    my $tag_id = _optional_id(scalar $cgi->param('tag_id'));
    push @parts, "list_id=$list_id" if $list_id;
    push @parts, "tag_id=$tag_id" if $tag_id;
    return 'todo.cgi?' . join('&', @parts);
}

1;
