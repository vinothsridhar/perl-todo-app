package Todo::DB;

use strict;
use warnings;
use DBI;
use File::Path qw(make_path);
use File::Spec;

sub new {
    my ($class, %args) = @_;
    my $base_dir = $args{base_dir} || '.';
    my $data_dir = File::Spec->catdir($base_dir, 'data');
    make_path($data_dir) unless -d $data_dir;

    my $db_file = File::Spec->catfile($data_dir, 'todos.sqlite');
    my $dbh = DBI->connect(
        "dbi:SQLite:dbname=$db_file",
        '',
        '',
        {
            RaiseError     => 1,
            PrintError     => 0,
            AutoCommit     => 1,
            sqlite_unicode => 1,
        }
    );
    $dbh->do('PRAGMA foreign_keys = ON');

    return bless { dbh => $dbh, db_file => $db_file }, $class;
}

sub dbh {
    my ($self) = @_;
    return $self->{dbh};
}

sub init_schema {
    my ($self) = @_;
    my $dbh = $self->dbh;

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL UNIQUE,
            password_hash TEXT NOT NULL,
            password_salt TEXT NOT NULL,
            first_name TEXT,
            last_name TEXT,
            email TEXT,
            updated_at TEXT,
            created_at TEXT NOT NULL
        )
    });
    $self->_ensure_column('users', 'first_name', 'TEXT');
    $self->_ensure_column('users', 'last_name', 'TEXT');
    $self->_ensure_column('users', 'email', 'TEXT');
    $self->_ensure_column('users', 'updated_at', 'TEXT');

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            token_hash TEXT NOT NULL UNIQUE,
            csrf_token TEXT NOT NULL,
            expires_at TEXT NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )
    });

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS todos (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            title TEXT NOT NULL,
            completed INTEGER NOT NULL DEFAULT 0,
            list_id INTEGER,
            due_at TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (list_id) REFERENCES todo_lists(id),
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )
    });
    $self->_ensure_column('todos', 'list_id', 'INTEGER');
    $self->_ensure_column('todos', 'due_at', 'TEXT');

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS todo_lists (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            created_at TEXT NOT NULL,
            UNIQUE (user_id, name),
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )
    });

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS tags (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            created_at TEXT NOT NULL,
            UNIQUE (user_id, name),
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )
    });

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS todo_tags (
            todo_id INTEGER NOT NULL,
            tag_id INTEGER NOT NULL,
            user_id INTEGER NOT NULL,
            PRIMARY KEY (todo_id, tag_id),
            FOREIGN KEY (todo_id) REFERENCES todos(id) ON DELETE CASCADE,
            FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE,
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )
    });

    $self->_migrate_inbox_lists;

    $dbh->do(q{
        CREATE TABLE IF NOT EXISTS todo_reminders (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            todo_id INTEGER NOT NULL,
            user_id INTEGER NOT NULL,
            remind_at TEXT NOT NULL,
            dismissed_at TEXT,
            created_at TEXT NOT NULL,
            FOREIGN KEY (todo_id) REFERENCES todos(id) ON DELETE CASCADE,
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        )
    });

    $dbh->do('CREATE INDEX IF NOT EXISTS idx_sessions_expires_at ON sessions (expires_at)');
    $dbh->do('CREATE INDEX IF NOT EXISTS idx_todos_user_completed ON todos (user_id, completed)');
    $dbh->do('CREATE INDEX IF NOT EXISTS idx_todos_user_due ON todos (user_id, due_at)');
    $dbh->do('CREATE INDEX IF NOT EXISTS idx_todos_user_list ON todos (user_id, list_id)');
    $dbh->do('CREATE INDEX IF NOT EXISTS idx_todo_tags_user_tag ON todo_tags (user_id, tag_id)');
    $dbh->do('CREATE INDEX IF NOT EXISTS idx_reminders_user_due ON todo_reminders (user_id, remind_at, dismissed_at)');
    $dbh->do('CREATE INDEX IF NOT EXISTS idx_reminders_todo ON todo_reminders (todo_id)');
}

sub _migrate_inbox_lists {
    my ($self) = @_;
    my $dbh = $self->dbh;
    my $now = $self->now;

    my $users = $dbh->selectall_arrayref('SELECT id FROM users', { Slice => {} });
    for my $user (@$users) {
        $dbh->do(q{
            INSERT OR IGNORE INTO todo_lists (user_id, name, created_at)
            VALUES (?, 'Inbox', ?)
        }, undef, $user->{id}, $now);

        my ($inbox_id) = $dbh->selectrow_array(
            'SELECT id FROM todo_lists WHERE user_id = ? AND name = ?',
            undef,
            $user->{id},
            'Inbox'
        );
        $dbh->do(q{
            UPDATE todos
            SET list_id = ?
            WHERE user_id = ? AND list_id IS NULL
        }, undef, $inbox_id, $user->{id});
    }
}

sub _ensure_column {
    my ($self, $table, $column, $definition) = @_;
    my $dbh = $self->dbh;
    my $columns = $dbh->selectall_arrayref("PRAGMA table_info($table)", { Slice => {} });
    for my $existing (@$columns) {
        return if $existing->{name} eq $column;
    }
    $dbh->do("ALTER TABLE $table ADD COLUMN $column $definition");
}

sub now {
    my ($self) = @_;
    my @t = gmtime;
    return sprintf(
        '%04d-%02d-%02dT%02d:%02d:%02dZ',
        $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]
    );
}

sub transaction {
    my ($self, $code) = @_;
    my $dbh = $self->dbh;
    my $wantarray = wantarray;

    local $dbh->{AutoCommit} = 0;
    my (@result, $result);
    eval {
        if ($wantarray) {
            @result = $code->($dbh);
        }
        else {
            $result = $code->($dbh);
        }
        $dbh->commit;
        1;
    } or do {
        my $error = $@ || 'transaction failed';
        eval { $dbh->rollback };
        die $error;
    };

    return $wantarray ? @result : $result;
}

1;
