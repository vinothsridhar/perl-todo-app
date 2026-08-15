package Todo::View;

use strict;
use warnings;
use CGI qw(escapeHTML);

sub new {
    my ($class) = @_;
    return bless {}, $class;
}

sub login_page {
    my ($self) = @_;
    return $self->_layout(
        'Login',
        _auth_form('Login', 'login', q{Need an account? <a href="todo.cgi?screen=signup">Sign up</a>})
    );
}

sub signup_page {
    my ($self) = @_;
    return $self->_layout(
        'Sign up',
        _auth_form('Create account', 'signup', q{Already have an account? <a href="todo.cgi">Log in</a>})
    );
}

sub todo_page {
    my ($self, $session, $todos, $counts, $filter, $reminders, $lists, $tags, $list_id, $tag_id) = @_;
    my $csrf = _h($session->{csrf_token});
    $reminders ||= [];
    $lists ||= [];
    $tags ||= [];

    my $items = @$todos
        ? join('', map { _todo_item($_, $csrf, $filter, $list_id, $tag_id) } @$todos)
        : q{<li class="empty">No todos here.</li>};

    my $body = qq{
        @{[$self->_topbar($session, 'todos')]}
        <main>
            @{[$self->_reminder_alerts($reminders, $csrf, $filter)]}
            <form method="post" action="todo.cgi" class="add-form">
                <input type="hidden" name="action" value="add_todo">
                <input type="hidden" name="csrf_token" value="$csrf">
                <input type="text" name="title" maxlength="255" placeholder="Add a todo" required autofocus>
                <label class="compact-label">List
                    @{[_list_select('list_id', $lists, undef)]}
                </label>
                <label class="compact-label">Due UTC
                    <input type="datetime-local" name="due_at">
                </label>
                <button type="submit">Add</button>
            </form>
            @{[$self->_filters($filter, $counts, $lists, $tags, $list_id, $tag_id)]}
            <ul class="todo-list">$items</ul>
        </main>
    };

    return $self->_layout('Todos', $body);
}

sub todo_detail_page {
    my ($self, $session, $todo, $reminders, $lists, $tags, $notice) = @_;
    my $csrf = _h($session->{csrf_token});
    my $id = _h($todo->{id});
    my $title = _h($todo->{title});
    my $due_value = _datetime_input_value($todo->{due_at});
    my $due_text = _format_datetime($todo->{due_at});
    my %selected_tags = map { $_->{id} => 1 } @{ $todo->{tags} || [] };
    my $reminder_rows = @$reminders
        ? join('', map { _reminder_row($_, $csrf, $id) } @$reminders)
        : q{<li class="empty">No reminders for this task.</li>};
    my $tag_checks = @$tags
        ? join('', map { _tag_checkbox($_, \%selected_tags) } @$tags)
        : q{<p class="muted">Create tags from the Organization page.</p>};
    my $message = $notice eq 'updated'
        ? q{<p class="notice">Task updated successfully.</p>}
        : '';

    my $body = qq{
        @{[$self->_topbar($session, 'todos')]}
        <main class="detail-layout">
            <p class="back-link"><a href="todo.cgi">Back to todos</a></p>
            <section class="panel">
                <h2>Task details</h2>
                $message
                <form method="post" action="todo.cgi" class="stack-form">
                    <input type="hidden" name="action" value="edit_todo_details">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <input type="hidden" name="id" value="$id">
                    <label>Task
                        <input type="text" name="title" value="$title" maxlength="255" required>
                    </label>
                    <label>Due date UTC
                        <input type="datetime-local" name="due_at" value="$due_value">
                    </label>
                    <label>List
                        @{[_list_select('list_id', $lists, $todo->{list_id})]}
                    </label>
                    <div>
                        <strong>Tags</strong>
                        <div class="tag-checks">$tag_checks</div>
                    </div>
                    <p class="muted">Current due date: $due_text</p>
                    <button type="submit">Save task</button>
                </form>
            </section>
            <section class="panel">
                <h2>Reminders</h2>
                <form method="post" action="todo.cgi" class="add-reminder-form">
                    <input type="hidden" name="action" value="add_reminder">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <input type="hidden" name="id" value="$id">
                    <label>Reminder time UTC
                        <input type="datetime-local" name="remind_at" required>
                    </label>
                    <button type="submit">Add reminder</button>
                </form>
                <ul class="reminder-list">$reminder_rows</ul>
            </section>
        </main>
    };

    return $self->_layout('Task details', $body);
}

sub organization_page {
    my ($self, $session, $lists, $tags) = @_;
    my $csrf = _h($session->{csrf_token});
    my $list_rows = @$lists ? join('', map { _list_manage_row($_, $csrf) } @$lists) : q{<li class="empty">No lists.</li>};
    my $tag_rows = @$tags ? join('', map { _tag_manage_row($_, $csrf) } @$tags) : q{<li class="empty">No tags.</li>};

    my $body = qq{
        @{[$self->_topbar($session, 'organization')]}
        <main class="profile-grid">
            <section class="panel">
                <h2>Lists</h2>
                <form method="post" action="todo.cgi" class="manage-form">
                    <input type="hidden" name="action" value="create_list">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <input type="text" name="name" maxlength="80" placeholder="New list" required>
                    <button type="submit">Create</button>
                </form>
                <ul class="manage-list">$list_rows</ul>
            </section>
            <section class="panel">
                <h2>Tags</h2>
                <form method="post" action="todo.cgi" class="manage-form">
                    <input type="hidden" name="action" value="create_tag">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <input type="text" name="name" maxlength="40" placeholder="New tag" required>
                    <button type="submit">Create</button>
                </form>
                <ul class="manage-list">$tag_rows</ul>
            </section>
        </main>
    };

    return $self->_layout('Organization', $body);
}

sub profile_page {
    my ($self, $session, $profile, $notice) = @_;
    my $csrf = _h($session->{csrf_token});
    my $username = _h($profile->{username});
    my $first_name = _h($profile->{first_name});
    my $last_name = _h($profile->{last_name});
    my $email = _h($profile->{email});
    my $message = '';

    if ($notice eq 'profile') {
        $message = q{<p class="notice">Profile updated.</p>};
    }
    elsif ($notice eq 'password') {
        $message = q{<p class="notice">Password changed.</p>};
    }

    my $body = qq{
        @{[$self->_topbar($session, 'profile')]}
        <main class="profile-grid">
            <section class="panel">
                <h2>Profile</h2>
                $message
                <form method="post" action="todo.cgi" class="stack-form">
                    <input type="hidden" name="action" value="update_profile">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <label>Username
                        <input type="text" value="$username" disabled>
                    </label>
                    <label>First name
                        <input type="text" name="first_name" value="$first_name" maxlength="80">
                    </label>
                    <label>Last name
                        <input type="text" name="last_name" value="$last_name" maxlength="80">
                    </label>
                    <label>Email
                        <input type="email" name="email" value="$email" maxlength="255">
                    </label>
                    <button type="submit">Save profile</button>
                </form>
            </section>
            <section class="panel">
                <h2>Password</h2>
                <form method="post" action="todo.cgi" class="stack-form">
                    <input type="hidden" name="action" value="change_password">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <label>Current password
                        <input type="password" name="current_password" minlength="8" required>
                    </label>
                    <label>New password
                        <input type="password" name="new_password" minlength="8" required>
                    </label>
                    <label>Confirm new password
                        <input type="password" name="confirm_password" minlength="8" required>
                    </label>
                    <button type="submit">Change password</button>
                </form>
            </section>
        </main>
    };

    return $self->_layout('Profile', $body);
}

sub error_page {
    my ($self, $message) = @_;
    my $safe = _h($message);
    return $self->_layout('Error', qq{
        <main class="auth-card">
            <h1>Request failed</h1>
            <p class="error">$safe</p>
            <p class="switch"><a href="todo.cgi">Back to app</a></p>
        </main>
    });
}

sub _topbar {
    my ($self, $session, $active) = @_;
    my $csrf = _h($session->{csrf_token});
    my $username = _h($session->{username});
    my $todos_class = $active eq 'todos' ? ' class="current"' : '';
    my $organization_class = $active eq 'organization' ? ' class="current"' : '';
    my $profile_class = $active eq 'profile' ? ' class="current"' : '';

    return qq{
        <header class="topbar">
            <div>
                <h1>Todo List</h1>
                <p>Signed in as <strong>$username</strong></p>
            </div>
            <nav class="app-nav">
                <a$todos_class href="todo.cgi">Todos</a>
                <a$organization_class href="todo.cgi?screen=organization">Organization</a>
                <a$profile_class href="todo.cgi?screen=profile">Profile</a>
            </nav>
            <form method="post" action="todo.cgi">
                <input type="hidden" name="action" value="logout">
                <input type="hidden" name="csrf_token" value="$csrf">
                <button type="submit" class="secondary">Logout</button>
            </form>
        </header>
    };
}

sub _auth_form {
    my ($title, $action, $switch_html) = @_;
    my $safe_title = _h($title);
    my $safe_action = _h($action);
    return qq{
        <main class="auth-card">
            <h1>$safe_title</h1>
            <form method="post" action="todo.cgi">
                <input type="hidden" name="action" value="$safe_action">
                <label>Username
                    <input type="text" name="username" minlength="3" maxlength="32" pattern="[A-Za-z0-9_-]+" required>
                </label>
                <label>Password
                    <input type="password" name="password" minlength="8" required>
                </label>
                <button type="submit">$safe_title</button>
            </form>
            <p class="switch">$switch_html</p>
        </main>
    };
}

sub _todo_item {
    my ($todo, $csrf, $filter, $list_id, $tag_id) = @_;
    my $id = _h($todo->{id});
    my $title = _h($todo->{title});
    my $done_class = $todo->{completed} ? ' done' : '';
    my $safe_filter = _h($filter);
    my $safe_list_id = _h($list_id || '');
    my $safe_tag_id = _h($tag_id || '');
    my $due_meta = _todo_due_meta($todo);
    my $org_meta = _todo_org_meta($todo);

    return qq{
        <li class="todo$done_class" data-todo-id="$id">
            <form method="post" action="todo.cgi" class="toggle-form">
                <input type="hidden" name="action" value="toggle_todo">
                <input type="hidden" name="csrf_token" value="$csrf">
                <input type="hidden" name="id" value="$id">
                <input type="hidden" name="filter" value="$safe_filter">
                <input type="hidden" name="list_id" value="$safe_list_id">
                <input type="hidden" name="tag_id" value="$safe_tag_id">
                <button type="submit" class="check" aria-label="Toggle todo"></button>
            </form>
            <div class="todo-body">
                <span class="title">$title</span>
                $due_meta
                $org_meta
            </div>
            <a class="button-link secondary" href="todo.cgi?screen=todo&id=$id">Edit</a>
            <form method="post" action="todo.cgi" class="delete-form">
                <input type="hidden" name="action" value="delete_todo">
                <input type="hidden" name="csrf_token" value="$csrf">
                <input type="hidden" name="id" value="$id">
                <input type="hidden" name="filter" value="$safe_filter">
                <input type="hidden" name="list_id" value="$safe_list_id">
                <input type="hidden" name="tag_id" value="$safe_tag_id">
                <button type="submit" class="danger">Delete</button>
            </form>
        </li>
    };
}

sub _todo_org_meta {
    my ($todo) = @_;
    my $list = _h($todo->{list_name} || 'Inbox');
    my $tags = join(' ', map { '<span class="tag-pill">#' . _h($_->{name}) . '</span>' } @{ $todo->{tags} || [] });
    return qq{<span class="meta">List: $list $tags</span>};
}

sub _todo_due_meta {
    my ($todo) = @_;
    return '' unless $todo->{due_at};
    my $due = _format_datetime($todo->{due_at});
    my $overdue = !$todo->{completed} && $todo->{due_at} lt _now_utc();
    my $label = $overdue ? q{ <strong class="overdue">Overdue</strong>} : '';
    return qq{<span class="meta">Due $due$label</span>};
}

sub _reminder_alerts {
    my ($self, $reminders, $csrf, $filter) = @_;
    return '' unless @$reminders;
    my $safe_filter = _h($filter);
    my $items = join('', map {
        my $id = _h($_->{id});
        my $todo_id = _h($_->{todo_id});
        my $title = _h($_->{title});
        my $when = _format_datetime($_->{remind_at});
        qq{
            <li class="alert-item">
                <div><strong>Reminder:</strong> <a href="todo.cgi?screen=todo&id=$todo_id">$title</a><span class="meta"> $when</span></div>
                <form method="post" action="todo.cgi">
                    <input type="hidden" name="action" value="dismiss_reminder">
                    <input type="hidden" name="csrf_token" value="$csrf">
                    <input type="hidden" name="reminder_id" value="$id">
                    <input type="hidden" name="filter" value="$safe_filter">
                    <button type="submit" class="secondary">Dismiss</button>
                </form>
            </li>
        };
    } @$reminders);

    return qq{<section class="reminder-alerts"><h2>Reminders</h2><ul>$items</ul></section>};
}

sub _reminder_row {
    my ($reminder, $csrf, $todo_id) = @_;
    my $id = _h($reminder->{id});
    my $when = _format_datetime($reminder->{remind_at});
    my $dismissed = $reminder->{dismissed_at}
        ? '<span class="meta">Dismissed ' . _format_datetime($reminder->{dismissed_at}) . '</span>'
        : '<span class="meta">Pending</span>';

    return qq{
        <li class="reminder-row">
            <div><strong>$when</strong>$dismissed</div>
            <form method="post" action="todo.cgi">
                <input type="hidden" name="action" value="delete_reminder">
                <input type="hidden" name="csrf_token" value="$csrf">
                <input type="hidden" name="todo_id" value="$todo_id">
                <input type="hidden" name="reminder_id" value="$id">
                <button type="submit" class="danger">Remove</button>
            </form>
        </li>
    };
}

sub _list_select {
    my ($name, $lists, $selected_id) = @_;
    my $safe_name = _h($name);
    my $options = join('', map {
        my $selected = defined($selected_id) && $selected_id == $_->{id} ? ' selected' : '';
        '<option value="' . _h($_->{id}) . '"' . $selected . '>' . _h($_->{name}) . '</option>'
    } @$lists);
    return qq{<select name="$safe_name" required>$options</select>};
}

sub _tag_checkbox {
    my ($tag, $selected) = @_;
    my $id = _h($tag->{id});
    my $name = _h($tag->{name});
    my $checked = $selected->{$tag->{id}} ? ' checked' : '';
    return qq{<label class="check-label"><input type="checkbox" name="tag_id" value="$id"$checked> #$name</label>};
}

sub _list_manage_row {
    my ($list, $csrf) = @_;
    my $id = _h($list->{id});
    my $name = _h($list->{name});
    my $count = _h($list->{todo_count} || 0);
    my $delete = $list->{name} eq 'Inbox'
        ? q{<span class="meta">Default</span>}
        : qq{
            <form method="post" action="todo.cgi">
                <input type="hidden" name="action" value="delete_list">
                <input type="hidden" name="csrf_token" value="$csrf">
                <input type="hidden" name="list_id" value="$id">
                <button type="submit" class="danger">Delete</button>
            </form>
        };
    return qq{<li class="manage-row"><div><strong>$name</strong><span class="meta">$count todos</span></div>$delete</li>};
}

sub _tag_manage_row {
    my ($tag, $csrf) = @_;
    my $id = _h($tag->{id});
    my $name = _h($tag->{name});
    my $count = _h($tag->{todo_count} || 0);
    return qq{
        <li class="manage-row">
            <div><strong>#$name</strong><span class="meta">$count todos</span></div>
            <form method="post" action="todo.cgi">
                <input type="hidden" name="action" value="delete_tag">
                <input type="hidden" name="csrf_token" value="$csrf">
                <input type="hidden" name="tag_id" value="$id">
                <button type="submit" class="danger">Delete</button>
            </form>
        </li>
    };
}

sub _filter_url {
    my ($filter, $list_id, $tag_id) = @_;
    my @parts = ('filter=' . _h($filter));
    push @parts, 'list_id=' . _h($list_id) if defined($list_id) && length($list_id);
    push @parts, 'tag_id=' . _h($tag_id) if defined($tag_id) && length($tag_id);
    return 'todo.cgi?' . join('&', @parts);
}

sub _filters {
    my ($self, $filter, $counts, $lists, $tags, $list_id, $tag_id) = @_;
    my @links;
    for my $name (qw(all active completed)) {
        my $class = $filter eq $name ? ' class="current"' : '';
        my $label = ucfirst($name) . ' (' . ($counts->{$name} || 0) . ')';
        push @links, qq{<a$class href="} . _filter_url($name, $list_id, $tag_id) . qq{">} . _h($label) . q{</a>};
    }
    my $list_options = '<option value="">All lists</option>' . join('', map {
        my $selected = defined($list_id) && $list_id == $_->{id} ? ' selected' : '';
        '<option value="' . _h($_->{id}) . '"' . $selected . '>' . _h($_->{name}) . '</option>'
    } @$lists);
    my $tag_options = '<option value="">All tags</option>' . join('', map {
        my $selected = defined($tag_id) && $tag_id == $_->{id} ? ' selected' : '';
        '<option value="' . _h($_->{id}) . '"' . $selected . '>#' . _h($_->{name}) . '</option>'
    } @$tags);

    return '<nav class="filters">' . join('', @links) . qq{
        <form method="get" action="todo.cgi" class="filter-form">
            <input type="hidden" name="filter" value="@{[_h($filter)]}">
            <select name="list_id">$list_options</select>
            <select name="tag_id">$tag_options</select>
            <button type="submit" class="secondary">Filter</button>
        </form>
    } . '</nav>';
}

sub _layout {
    my ($self, $title, $body) = @_;
    my $safe_title = _h($title);
    return qq{<!doctype html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>$safe_title</title>
    <style>
        * { box-sizing: border-box; }
        body { margin: 0; font-family: Arial, Helvetica, sans-serif; background: #f4f7f6; color: #202426; }
        a { color: #176b63; }
        button, .button-link { border: 0; border-radius: 4px; background: #176b63; color: white; cursor: pointer; font-weight: 700; padding: 10px 14px; text-align: center; text-decoration: none; }
        button:hover, .button-link:hover { background: #0f4f49; }
        input, select { border: 1px solid #b9c4c0; border-radius: 4px; font: inherit; padding: 10px; width: 100%; }
        main, .topbar { max-width: 860px; margin: 0 auto; padding: 24px; }
        .topbar { align-items: center; display: flex; justify-content: space-between; gap: 16px; }
        h1 { font-size: 28px; margin: 0 0 6px; }
        h2 { font-size: 20px; margin: 0 0 16px; }
        p { margin: 0; }
        .auth-card { max-width: 420px; margin-top: 48px; background: #fff; border: 1px solid #d8e0dd; border-radius: 8px; }
        .auth-card form { display: grid; gap: 16px; margin-top: 20px; }
        label { display: grid; gap: 6px; font-weight: 700; }
        .switch { margin-top: 16px; }
        .notice { background: #dcefeb; border: 1px solid #9fc9c2; border-radius: 4px; color: #0f4f49; margin: 0 0 16px; padding: 10px; }
        .error { color: #9a1b1b; line-height: 1.4; }
        .app-nav { display: flex; gap: 8px; flex-wrap: wrap; }
        .app-nav a { border: 1px solid #c8d3cf; border-radius: 4px; color: #202426; padding: 8px 10px; text-decoration: none; }
        .app-nav .current { background: #dcefeb; border-color: #176b63; color: #0f4f49; font-weight: 700; }
        .add-form { align-items: end; display: grid; grid-template-columns: 1fr minmax(150px, 190px) minmax(190px, 240px) auto; gap: 10px; margin-bottom: 18px; }
        .compact-label { font-size: 13px; }
        .profile-grid { display: grid; gap: 18px; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); }
        .detail-layout { display: grid; gap: 18px; }
        .panel { background: #fff; border: 1px solid #d8e0dd; border-radius: 6px; padding: 18px; }
        .stack-form { display: grid; gap: 16px; }
        .manage-form { align-items: end; display: grid; gap: 10px; grid-template-columns: 1fr auto; margin-bottom: 16px; }
        .add-reminder-form { align-items: end; display: grid; gap: 10px; grid-template-columns: minmax(220px, 1fr) auto; margin-bottom: 16px; }
        .filters { align-items: center; display: flex; gap: 8px; margin: 0 0 18px; flex-wrap: wrap; }
        .filters a { border: 1px solid #c8d3cf; border-radius: 4px; color: #202426; padding: 8px 10px; text-decoration: none; }
        .filters .current { background: #dcefeb; border-color: #176b63; color: #0f4f49; font-weight: 700; }
        .filter-form { align-items: center; display: flex; gap: 8px; flex-wrap: wrap; }
        .filter-form select { min-width: 150px; width: auto; }
        .todo-list { display: grid; gap: 10px; list-style: none; margin: 0; padding: 0; }
        .todo, .empty { align-items: center; background: #fff; border: 1px solid #d8e0dd; border-radius: 6px; display: grid; grid-template-columns: auto 1fr auto auto; gap: 10px; padding: 12px; }
        .empty { display: block; color: #68736f; }
        .todo-body { display: grid; gap: 4px; min-width: 0; }
        .edit-form { align-items: center; display: grid; grid-template-columns: 1fr auto auto; gap: 10px; min-width: 0; }
        .title { overflow-wrap: anywhere; }
        .meta { color: #68736f; font-size: 13px; font-weight: 400; }
        .tag-pill { background: #e7eeeb; border-radius: 4px; color: #176b63; display: inline-block; margin-left: 6px; padding: 2px 6px; }
        .tag-checks { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 8px; }
        .check-label { align-items: center; border: 1px solid #c8d3cf; border-radius: 4px; display: inline-flex; gap: 6px; padding: 8px 10px; }
        .check-label input { width: auto; }
        .muted { color: #68736f; font-size: 14px; }
        .back-link { margin: 0; }
        .overdue { background: #f7dada; border-radius: 4px; color: #9a1b1b; padding: 2px 6px; }
        .reminder-alerts { background: #fff8dc; border: 1px solid #e1c86a; border-radius: 6px; margin-bottom: 18px; padding: 16px; }
        .reminder-alerts ul, .reminder-list, .manage-list { display: grid; gap: 10px; list-style: none; margin: 0; padding: 0; }
        .alert-item, .reminder-row, .manage-row { align-items: center; display: grid; gap: 10px; grid-template-columns: 1fr auto; }
        .manage-row .meta { display: block; }
        .done .title { color: #68736f; text-decoration: line-through; }
        .edit-input, .save-button, .editing .title, .editing .edit-button { display: none; }
        .editing .edit-input, .editing .save-button { display: block; }
        .check { align-items: center; background: #e7eeeb; color: #176b63; display: inline-flex; height: 36px; justify-content: center; padding: 0; width: 36px; }
        .check::before { content: ""; }
        .done .check::before { content: "\\2713"; }
        .secondary { background: #51605c; }
        .danger { background: #a12b2b; }
        \@media (max-width: 640px) {
            .topbar, .todo { align-items: stretch; grid-template-columns: 1fr; }
            .topbar { display: grid; }
            .add-form, .edit-form, .profile-grid, .add-reminder-form, .alert-item, .reminder-row, .manage-form, .manage-row { grid-template-columns: 1fr; }
        }
    </style>
</head>
<body>
$body
    <script>
        document.addEventListener('click', function (event) {
            if (event.target.classList.contains('edit-button')) {
                var form = event.target.closest('.edit-form');
                form.classList.add('editing');
                form.querySelector('.edit-input').focus();
            }
        });
        document.addEventListener('submit', function (event) {
            if (event.target.classList.contains('delete-form') && !confirm('Delete this todo?')) {
                event.preventDefault();
            }
        });
    </script>
</body>
</html>
};
}

sub _h {
    my ($value) = @_;
    return escapeHTML(defined $value ? $value : '');
}

sub _format_datetime {
    my ($value) = @_;
    return 'Not set' unless defined($value) && length($value);
    my $safe = _h($value);
    $safe =~ s/T/ /;
    $safe =~ s/:00Z\z/ UTC/;
    $safe =~ s/Z\z/ UTC/;
    return $safe;
}

sub _datetime_input_value {
    my ($value) = @_;
    return '' unless defined($value) && length($value);
    my $safe = _h($value);
    $safe =~ s/:00Z\z//;
    $safe =~ s/Z\z//;
    return $safe;
}

sub _now_utc {
    my @t = gmtime;
    return sprintf(
        '%04d-%02d-%02dT%02d:%02d:%02dZ',
        $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]
    );
}

1;
