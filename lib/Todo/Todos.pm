package Todo::Todos;

use strict;
use warnings;

sub new {
    my ($class, %args) = @_;
    return bless { db => $args{db} }, $class;
}

sub list {
    my ($self, $user_id, $filter, %opts) = @_;
    $filter ||= 'all';

    my $sql = q{
        SELECT t.id, t.title, t.completed, t.list_id, t.due_at, t.created_at, t.updated_at,
               l.name AS list_name
        FROM todos t
        LEFT JOIN todo_lists l ON l.id = t.list_id AND l.user_id = t.user_id
    };
    my @where = ('t.user_id = ?');
    my @bind = ($user_id);

    if ($filter eq 'active') {
        push @where, 't.completed = 0';
    }
    elsif ($filter eq 'completed') {
        push @where, 't.completed = 1';
    }

    if ($opts{list_id}) {
        push @where, 't.list_id = ?';
        push @bind, _clean_id($opts{list_id});
    }

    if ($opts{tag_id}) {
        $sql .= q{
            JOIN todo_tags tt_filter ON tt_filter.todo_id = t.id
                AND tt_filter.user_id = t.user_id
                AND tt_filter.tag_id = ?
        };
        unshift @bind, _clean_id($opts{tag_id});
    }

    $sql .= ' WHERE ' . join(' AND ', @where);
    $sql .= ' ORDER BY t.completed ASC, t.due_at IS NULL ASC, t.due_at ASC, t.id DESC';

    my $todos = $self->{db}->dbh->selectall_arrayref($sql, { Slice => {} }, @bind);
    $self->_attach_tags($user_id, $todos);
    return $todos;
}

sub add {
    my ($self, $user_id, $title, $due_at, $list_id) = @_;
    $title = _clean_title($title);
    $due_at = _clean_datetime_optional($due_at);
    $list_id = $self->_list_id_or_inbox($user_id, $list_id);
    my $now = $self->{db}->now;

    $self->{db}->dbh->do(q{
        INSERT INTO todos (user_id, list_id, title, completed, due_at, created_at, updated_at)
        VALUES (?, ?, ?, 0, ?, ?, ?)
    }, undef, $user_id, $list_id, $title, $due_at, $now, $now);
}

sub get {
    my ($self, $user_id, $todo_id) = @_;
    my $todo = $self->{db}->dbh->selectrow_hashref(q{
        SELECT t.id, t.title, t.completed, t.list_id, t.due_at, t.created_at, t.updated_at,
               l.name AS list_name
        FROM todos t
        LEFT JOIN todo_lists l ON l.id = t.list_id AND l.user_id = t.user_id
        WHERE t.id = ? AND t.user_id = ?
    }, undef, _clean_id($todo_id), $user_id);
    return unless $todo;
    $todo->{tags} = $self->todo_tags($user_id, $todo->{id});
    return $todo;
}

sub toggle {
    my ($self, $user_id, $todo_id) = @_;
    my $now = $self->{db}->now;
    $self->{db}->dbh->do(q{
        UPDATE todos
        SET completed = CASE completed WHEN 1 THEN 0 ELSE 1 END,
            updated_at = ?
        WHERE id = ? AND user_id = ?
    }, undef, $now, _clean_id($todo_id), $user_id);
}

sub edit {
    my ($self, $user_id, $todo_id, $title) = @_;
    $title = _clean_title($title);
    my $now = $self->{db}->now;
    $self->{db}->dbh->do(q{
        UPDATE todos
        SET title = ?, updated_at = ?
        WHERE id = ? AND user_id = ?
    }, undef, $title, $now, _clean_id($todo_id), $user_id);
}

sub edit_details {
    my ($self, $user_id, $todo_id, $title, $due_at, $list_id, $tag_ids) = @_;
    $todo_id = _clean_id($todo_id);
    die "Todo was not found.\n" unless $self->get($user_id, $todo_id);
    $title = _clean_title($title);
    $due_at = _clean_datetime_optional($due_at);
    $list_id = $self->_validate_list_id($user_id, $list_id);
    my @tag_ids = $self->_validate_tag_ids($user_id, $tag_ids || []);
    my $now = $self->{db}->now;

    $self->{db}->transaction(sub {
        my ($dbh) = @_;
        $dbh->do(q{
            UPDATE todos
            SET title = ?, due_at = ?, list_id = ?, updated_at = ?
            WHERE id = ? AND user_id = ?
        }, undef, $title, $due_at, $list_id, $now, $todo_id, $user_id);
        $dbh->do('DELETE FROM todo_tags WHERE todo_id = ? AND user_id = ?', undef, $todo_id, $user_id);
        for my $tag_id (@tag_ids) {
            $dbh->do(q{
                INSERT INTO todo_tags (todo_id, tag_id, user_id)
                VALUES (?, ?, ?)
            }, undef, $todo_id, $tag_id, $user_id);
        }
    });
}

sub delete {
    my ($self, $user_id, $todo_id) = @_;
    $self->{db}->dbh->do(
        'DELETE FROM todos WHERE id = ? AND user_id = ?',
        undef,
        _clean_id($todo_id),
        $user_id
    );
}

sub lists {
    my ($self, $user_id) = @_;
    $self->inbox_list_id($user_id);
    return $self->{db}->dbh->selectall_arrayref(q{
        SELECT l.id, l.name, COUNT(t.id) AS todo_count
        FROM todo_lists l
        LEFT JOIN todos t ON t.list_id = l.id AND t.user_id = l.user_id
        WHERE l.user_id = ?
        GROUP BY l.id, l.name
        ORDER BY CASE WHEN l.name = 'Inbox' THEN 0 ELSE 1 END, lower(l.name)
    }, { Slice => {} }, $user_id);
}

sub tags {
    my ($self, $user_id) = @_;
    return $self->{db}->dbh->selectall_arrayref(q{
        SELECT tg.id, tg.name, COUNT(tt.todo_id) AS todo_count
        FROM tags tg
        LEFT JOIN todo_tags tt ON tt.tag_id = tg.id AND tt.user_id = tg.user_id
        WHERE tg.user_id = ?
        GROUP BY tg.id, tg.name
        ORDER BY lower(tg.name)
    }, { Slice => {} }, $user_id);
}

sub todo_tags {
    my ($self, $user_id, $todo_id) = @_;
    return $self->{db}->dbh->selectall_arrayref(q{
        SELECT tg.id, tg.name
        FROM tags tg
        JOIN todo_tags tt ON tt.tag_id = tg.id AND tt.user_id = tg.user_id
        WHERE tt.user_id = ? AND tt.todo_id = ?
        ORDER BY lower(tg.name)
    }, { Slice => {} }, $user_id, _clean_id($todo_id));
}

sub create_list {
    my ($self, $user_id, $name) = @_;
    $name = _clean_list_name($name);
    eval {
        $self->{db}->dbh->do(q{
            INSERT INTO todo_lists (user_id, name, created_at)
            VALUES (?, ?, ?)
        }, undef, $user_id, $name, $self->{db}->now);
        1;
    } or do {
        die "List already exists.\n";
    };
}

sub delete_list {
    my ($self, $user_id, $list_id) = @_;
    $list_id = _clean_id($list_id);
    my $list = $self->_list($user_id, $list_id) or die "List was not found.\n";
    die "Inbox cannot be deleted.\n" if $list->{name} eq 'Inbox';
    my ($count) = $self->{db}->dbh->selectrow_array(
        'SELECT COUNT(*) FROM todos WHERE user_id = ? AND list_id = ?',
        undef,
        $user_id,
        $list_id
    );
    die "List must be empty before it can be deleted.\n" if $count;
    $self->{db}->dbh->do('DELETE FROM todo_lists WHERE id = ? AND user_id = ?', undef, $list_id, $user_id);
}

sub create_tag {
    my ($self, $user_id, $name) = @_;
    $name = _clean_tag_name($name);
    eval {
        $self->{db}->dbh->do(q{
            INSERT INTO tags (user_id, name, created_at)
            VALUES (?, ?, ?)
        }, undef, $user_id, $name, $self->{db}->now);
        1;
    } or do {
        die "Tag already exists.\n";
    };
}

sub delete_tag {
    my ($self, $user_id, $tag_id) = @_;
    $tag_id = _clean_id($tag_id);
    $self->_tag($user_id, $tag_id) or die "Tag was not found.\n";
    $self->{db}->dbh->do('DELETE FROM tags WHERE id = ? AND user_id = ?', undef, $tag_id, $user_id);
}

sub inbox_list_id {
    my ($self, $user_id) = @_;
    my ($id) = $self->{db}->dbh->selectrow_array(
        'SELECT id FROM todo_lists WHERE user_id = ? AND name = ?',
        undef,
        $user_id,
        'Inbox'
    );
    return $id if $id;

    $self->{db}->dbh->do(q{
        INSERT INTO todo_lists (user_id, name, created_at)
        VALUES (?, 'Inbox', ?)
    }, undef, $user_id, $self->{db}->now);
    ($id) = $self->{db}->dbh->selectrow_array(
        'SELECT id FROM todo_lists WHERE user_id = ? AND name = ?',
        undef,
        $user_id,
        'Inbox'
    );
    return $id;
}

sub reminders {
    my ($self, $user_id, $todo_id) = @_;
    return $self->{db}->dbh->selectall_arrayref(q{
        SELECT id, todo_id, remind_at, dismissed_at, created_at
        FROM todo_reminders
        WHERE user_id = ? AND todo_id = ?
        ORDER BY remind_at ASC, id ASC
    }, { Slice => {} }, $user_id, _clean_id($todo_id));
}

sub add_reminder {
    my ($self, $user_id, $todo_id, $remind_at) = @_;
    $todo_id = _clean_id($todo_id);
    $remind_at = _clean_datetime_required($remind_at, 'Reminder time');
    die "Todo was not found.\n" unless $self->get($user_id, $todo_id);

    $self->{db}->dbh->do(q{
        INSERT INTO todo_reminders (todo_id, user_id, remind_at, created_at)
        VALUES (?, ?, ?, ?)
    }, undef, $todo_id, $user_id, $remind_at, $self->{db}->now);
}

sub delete_reminder {
    my ($self, $user_id, $reminder_id) = @_;
    $self->{db}->dbh->do(
        'DELETE FROM todo_reminders WHERE id = ? AND user_id = ?',
        undef,
        _clean_id($reminder_id),
        $user_id
    );
}

sub dismiss_reminder {
    my ($self, $user_id, $reminder_id) = @_;
    $self->{db}->dbh->do(q{
        UPDATE todo_reminders
        SET dismissed_at = ?
        WHERE id = ? AND user_id = ?
    }, undef, $self->{db}->now, _clean_id($reminder_id), $user_id);
}

sub pending_reminders {
    my ($self, $user_id) = @_;
    return $self->{db}->dbh->selectall_arrayref(q{
        SELECT r.id, r.todo_id, r.remind_at, t.title, t.due_at, t.completed
        FROM todo_reminders r
        JOIN todos t ON t.id = r.todo_id AND t.user_id = r.user_id
        WHERE r.user_id = ?
          AND r.dismissed_at IS NULL
          AND r.remind_at <= ?
          AND t.completed = 0
        ORDER BY r.remind_at ASC, r.id ASC
    }, { Slice => {} }, $user_id, $self->{db}->now);
}

sub counts {
    my ($self, $user_id) = @_;
    my $rows = $self->{db}->dbh->selectall_arrayref(q{
        SELECT completed, COUNT(*) AS total
        FROM todos
        WHERE user_id = ?
        GROUP BY completed
    }, { Slice => {} }, $user_id);

    my %counts = (active => 0, completed => 0);
    for my $row (@$rows) {
        if ($row->{completed}) {
            $counts{completed} = $row->{total};
        }
        else {
            $counts{active} = $row->{total};
        }
    }
    $counts{all} = $counts{active} + $counts{completed};
    return \%counts;
}

sub _attach_tags {
    my ($self, $user_id, $todos) = @_;
    return unless @$todos;
    my @ids = map { $_->{id} } @$todos;
    my $placeholders = join(',', ('?') x @ids);
    my $rows = $self->{db}->dbh->selectall_arrayref(qq{
        SELECT tt.todo_id, tg.id, tg.name
        FROM todo_tags tt
        JOIN tags tg ON tg.id = tt.tag_id AND tg.user_id = tt.user_id
        WHERE tt.user_id = ? AND tt.todo_id IN ($placeholders)
        ORDER BY lower(tg.name)
    }, { Slice => {} }, $user_id, @ids);

    my %by_todo;
    push @{ $by_todo{$_->{todo_id}} }, { id => $_->{id}, name => $_->{name} } for @$rows;
    for my $todo (@$todos) {
        $todo->{tags} = $by_todo{$todo->{id}} || [];
    }
}

sub _list_id_or_inbox {
    my ($self, $user_id, $list_id) = @_;
    return $self->inbox_list_id($user_id) unless defined($list_id) && length($list_id);
    return $self->_validate_list_id($user_id, $list_id);
}

sub _validate_list_id {
    my ($self, $user_id, $list_id) = @_;
    $list_id = _clean_id($list_id);
    die "List was not found.\n" unless $self->_list($user_id, $list_id);
    return $list_id;
}

sub _validate_tag_ids {
    my ($self, $user_id, $tag_ids) = @_;
    my %seen;
    my @clean = grep { !$seen{$_}++ } map { _clean_id($_) } @$tag_ids;
    return unless @clean;

    my $placeholders = join(',', ('?') x @clean);
    my ($count) = $self->{db}->dbh->selectrow_array(
        "SELECT COUNT(*) FROM tags WHERE user_id = ? AND id IN ($placeholders)",
        undef,
        $user_id,
        @clean
    );
    die "One or more tags were not found.\n" unless $count == @clean;
    return @clean;
}

sub _list {
    my ($self, $user_id, $list_id) = @_;
    return $self->{db}->dbh->selectrow_hashref(
        'SELECT id, name FROM todo_lists WHERE user_id = ? AND id = ?',
        undef,
        $user_id,
        $list_id
    );
}

sub _tag {
    my ($self, $user_id, $tag_id) = @_;
    return $self->{db}->dbh->selectrow_hashref(
        'SELECT id, name FROM tags WHERE user_id = ? AND id = ?',
        undef,
        $user_id,
        $tag_id
    );
}

sub _clean_title {
    my ($title) = @_;
    $title = '' unless defined $title;
    $title =~ s/^\s+|\s+$//g;
    die "Todo text is required.\n" unless length $title;
    die "Todo text must be 255 characters or less.\n" if length($title) > 255;
    return $title;
}

sub _clean_list_name {
    my ($name) = @_;
    $name = '' unless defined $name;
    $name =~ s/^\s+|\s+$//g;
    die "List name is required.\n" unless length $name;
    die "List name must be 80 characters or less.\n" if length($name) > 80;
    return $name;
}

sub _clean_tag_name {
    my ($name) = @_;
    $name = '' unless defined $name;
    $name =~ s/^\s+|\s+$//g;
    $name =~ s/\A#+//;
    $name = lc $name;
    die "Tag name is required.\n" unless length $name;
    die "Tag name must be 40 characters or less.\n" if length($name) > 40;
    die "Tag name must use letters, numbers, underscores, or hyphens.\n"
        unless $name =~ /\A[a-z0-9_-]+\z/;
    return $name;
}

sub _clean_id {
    my ($id) = @_;
    die "Invalid id.\n" unless defined($id) && $id =~ /\A[1-9][0-9]*\z/;
    return int($id);
}

sub _clean_datetime_optional {
    my ($value) = @_;
    $value = '' unless defined $value;
    $value =~ s/^\s+|\s+$//g;
    return undef unless length $value;
    return _clean_datetime_required($value, 'Date/time');
}

sub _clean_datetime_required {
    my ($value, $label) = @_;
    $value = '' unless defined $value;
    $value =~ s/^\s+|\s+$//g;

    if ($value =~ /\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?(?:Z)?\z/) {
        my ($year, $month, $day, $hour, $minute, $second) = ($1, $2, $3, $4, $5, $6 || '00');
        die "$label is invalid.\n" unless $month >= 1 && $month <= 12;
        die "$label is invalid.\n" unless $day >= 1 && $day <= 31;
        die "$label is invalid.\n" unless $hour >= 0 && $hour <= 23;
        die "$label is invalid.\n" unless $minute >= 0 && $minute <= 59;
        die "$label is invalid.\n" unless $second >= 0 && $second <= 59;
        return sprintf('%04d-%02d-%02dT%02d:%02d:%02dZ', $year, $month, $day, $hour, $minute, $second);
    }

    die "$label must use UTC format YYYY-MM-DDTHH:MM.\n";
}

1;
