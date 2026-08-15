# Legacy Perl CGI Todo App

A small modular Perl CGI todo app with username/password authentication,
SQLite persistence, server-rendered HTML forms, inline CSS, and inline
JavaScript.

## Structure

- `todo.cgi` is the CGI entrypoint.
- `lib/Todo/DB.pm` owns SQLite connection and schema setup.
- `lib/Todo/Auth.pm` owns signup, login, logout, sessions, password hashing, and CSRF.
- `lib/Todo/Auth.pm` also owns profile updates and password changes.
- `lib/Todo/Todos.pm` owns todo CRUD.
- `lib/Todo/Router.pm` maps CGI requests to app actions.
- `lib/Todo/View.pm` renders HTML, CSS, and JavaScript.

## Requirements

The app uses Perl modules available on the target machine:

- `CGI`
- `DBI`
- `DBD::SQLite`
- `Digest::SHA`
- `MIME::Base64`

## Run

For local development:

```sh
perl run.pl
```

Then open:

```text
http://127.0.0.1:8080/
```

Use a different port with either form:

```sh
perl run.pl 9090
PORT=9090 perl run.pl
```

For a real legacy deployment, put the project where your web server can execute
CGI scripts and route requests to `todo.cgi`.

For a quick local syntax check:

```sh
perl -c todo.cgi
perl -c lib/Todo/*.pm
```

The SQLite database is created automatically at `data/todos.sqlite` on first
request.

## Security Notes

- Passwords are stored using PBKDF2-HMAC-SHA256 with per-user salts.
- Sessions are stored as hashed random tokens in SQLite.
- Session cookies use `HttpOnly` and `SameSite=Lax`.
- POST actions require CSRF tokens.
- User-controlled output is HTML-escaped.

## Profile

Logged-in users can open the Profile page from the header to update:

- First name
- Last name
- Email
- Password

Password changes require the current password and a matching confirmation.

## Due Dates And Reminders

Todos can have an optional due date. Due dates are entered and displayed as UTC
date-times. Active todos with a past due date are marked overdue.

Open a todo from its Edit link to manage details:

- Update the task title.
- Set, change, or clear the due date.
- Add multiple reminder date-times.
- Remove reminders.

Reminders are in-app alerts. When a reminder time has passed, the reminder is
shown above the todo list the next time the user loads the app. Dismissed
reminders are not shown again.

## Lists And Tags

Todos are organized with both strict lists and flexible tags:

- Every todo belongs to exactly one list.
- Each user gets an `Inbox` list automatically.
- A todo can have multiple tags.
- Tags are displayed with `#`.

Open Organization from the header to create or delete lists and tags. Lists with
todos cannot be deleted. Deleting a tag removes the tag association but does not
delete any todos.

The todo page can be filtered by status, list, and tag. Open a todo from its Edit
link to change its list or assign multiple tags.

Use HTTPS at the web server layer for any non-local deployment.
