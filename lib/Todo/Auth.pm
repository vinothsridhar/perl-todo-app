package Todo::Auth;

use strict;
use warnings;
use Digest::SHA qw(hmac_sha256 sha256_hex);
use MIME::Base64 qw(encode_base64 decode_base64);

my $PBKDF2_ITERATIONS = 120_000;
my $SESSION_DAYS = 7;

sub new {
    my ($class, %args) = @_;
    return bless { db => $args{db} }, $class;
}

sub current_session {
    my ($self, $cgi) = @_;
    my $token = $cgi->cookie('todo_session') || '';
    return unless length $token;

    my $token_hash = sha256_hex($token);
    my $row = $self->{db}->dbh->selectrow_hashref(q{
        SELECT s.id AS session_id, s.user_id, s.csrf_token, s.expires_at,
               u.username, u.first_name, u.last_name, u.email
        FROM sessions s
        JOIN users u ON u.id = s.user_id
        WHERE s.token_hash = ?
    }, undef, $token_hash);
    return unless $row;

    if ($row->{expires_at} le $self->{db}->now) {
        $self->{db}->dbh->do('DELETE FROM sessions WHERE id = ?', undef, $row->{session_id});
        return;
    }

    return $row;
}

sub signup {
    my ($self, $username, $password) = @_;
    $username = _normalize_username($username);
    _validate_username($username);
    _validate_password($password);

    my $salt = _random_b64(16);
    my $hash = _password_hash($password, $salt);
    my $now = $self->{db}->now;

    eval {
        $self->{db}->dbh->do(q{
            INSERT INTO users (username, password_hash, password_salt, created_at)
            VALUES (?, ?, ?, ?)
        }, undef, $username, $hash, $salt, $now);
        1;
    } or do {
        die "Username is already taken.\n";
    };

    return $self->login($username, $password);
}

sub login {
    my ($self, $username, $password) = @_;
    $username = _normalize_username($username);
    my $user = $self->{db}->dbh->selectrow_hashref(
        'SELECT * FROM users WHERE username = ?',
        undef,
        $username
    );
    die "Invalid username or password.\n" unless $user;

    my $expected = _password_hash($password, $user->{password_salt});
    die "Invalid username or password.\n" unless _secure_eq($expected, $user->{password_hash});

    $self->{db}->dbh->do('DELETE FROM sessions WHERE user_id = ?', undef, $user->{id});

    my $token = _random_b64(32);
    my $csrf = _random_b64(32);
    my $now = $self->{db}->now;
    my $expires = _future_time($SESSION_DAYS);

    $self->{db}->dbh->do(q{
        INSERT INTO sessions (user_id, token_hash, csrf_token, expires_at, created_at)
        VALUES (?, ?, ?, ?, ?)
    }, undef, $user->{id}, sha256_hex($token), $csrf, $expires, $now);

    return {
        token      => $token,
        csrf_token => $csrf,
        user_id    => $user->{id},
        username   => $user->{username},
        expires    => $expires,
    };
}

sub logout {
    my ($self, $session) = @_;
    return unless $session;
    $self->{db}->dbh->do('DELETE FROM sessions WHERE id = ?', undef, $session->{session_id});
}

sub profile {
    my ($self, $user_id) = @_;
    return $self->{db}->dbh->selectrow_hashref(q{
        SELECT id, username, first_name, last_name, email, created_at, updated_at
        FROM users
        WHERE id = ?
    }, undef, $user_id);
}

sub update_profile {
    my ($self, $user_id, %fields) = @_;
    my $first_name = _clean_optional_text($fields{first_name}, 'First name', 80);
    my $last_name  = _clean_optional_text($fields{last_name}, 'Last name', 80);
    my $email      = _clean_email($fields{email});
    my $now        = $self->{db}->now;

    $self->{db}->dbh->do(q{
        UPDATE users
        SET first_name = ?, last_name = ?, email = ?, updated_at = ?
        WHERE id = ?
    }, undef, $first_name, $last_name, $email, $now, $user_id);
}

sub change_password {
    my ($self, $user_id, $current_password, $new_password, $confirm_password) = @_;
    die "New password and confirmation do not match.\n"
        unless defined($new_password) && defined($confirm_password) && $new_password eq $confirm_password;
    _validate_password($new_password);

    my $user = $self->{db}->dbh->selectrow_hashref(
        'SELECT * FROM users WHERE id = ?',
        undef,
        $user_id
    );
    die "User account was not found.\n" unless $user;

    my $current_hash = _password_hash($current_password, $user->{password_salt});
    die "Current password is incorrect.\n" unless _secure_eq($current_hash, $user->{password_hash});

    my $salt = _random_b64(16);
    my $hash = _password_hash($new_password, $salt);
    my $now = $self->{db}->now;

    $self->{db}->dbh->do(q{
        UPDATE users
        SET password_hash = ?, password_salt = ?, updated_at = ?
        WHERE id = ?
    }, undef, $hash, $salt, $now, $user_id);
}

sub require_csrf {
    my ($self, $cgi, $session) = @_;
    die "Your session has expired. Please log in again.\n" unless $session;
    my $posted = scalar($cgi->param('csrf_token')) || '';
    die "Invalid request token.\n" unless _secure_eq($posted, $session->{csrf_token});
}

sub session_cookie {
    my ($self, $cgi, $token) = @_;
    return $cgi->cookie(
        -name     => 'todo_session',
        -value    => $token,
        -expires  => '+' . $SESSION_DAYS . 'd',
        -httponly => 1,
        -samesite => 'Lax',
    );
}

sub expired_session_cookie {
    my ($self, $cgi) = @_;
    return $cgi->cookie(
        -name     => 'todo_session',
        -value    => '',
        -expires  => '-1d',
        -httponly => 1,
        -samesite => 'Lax',
    );
}

sub _normalize_username {
    my ($username) = @_;
    $username = '' unless defined $username;
    $username =~ s/^\s+|\s+$//g;
    return lc $username;
}

sub _validate_username {
    my ($username) = @_;
    die "Username must be 3 to 32 characters and use letters, numbers, underscores, or hyphens.\n"
        unless $username =~ /\A[a-z0-9_-]{3,32}\z/;
}

sub _validate_password {
    my ($password) = @_;
    die "Password must be at least 8 characters.\n" unless defined($password) && length($password) >= 8;
}

sub _clean_optional_text {
    my ($value, $label, $max_length) = @_;
    $value = '' unless defined $value;
    $value =~ s/^\s+|\s+$//g;
    die "$label must be $max_length characters or less.\n" if length($value) > $max_length;
    return length($value) ? $value : undef;
}

sub _clean_email {
    my ($email) = @_;
    $email = '' unless defined $email;
    $email =~ s/^\s+|\s+$//g;
    $email = lc $email;
    return undef unless length $email;
    die "Email must be 255 characters or less.\n" if length($email) > 255;
    die "Email address is invalid.\n"
        unless $email =~ /\A[^@\s]+@[^@\s]+\.[^@\s]+\z/;
    return $email;
}

sub _password_hash {
    my ($password, $salt_b64) = @_;
    my $salt = decode_base64($salt_b64);
    my $dk = _pbkdf2_hmac_sha256($password, $salt, $PBKDF2_ITERATIONS, 32);
    return join('$', 'pbkdf2-sha256', $PBKDF2_ITERATIONS, $salt_b64, encode_base64($dk, ''));
}

sub _pbkdf2_hmac_sha256 {
    my ($password, $salt, $iterations, $dk_len) = @_;
    my $hlen = 32;
    my $blocks = int(($dk_len + $hlen - 1) / $hlen);
    my $output = '';

    for my $block (1 .. $blocks) {
        my $u = hmac_sha256($salt . pack('N', $block), $password);
        my $t = $u;
        for (2 .. $iterations) {
            $u = hmac_sha256($u, $password);
            $t ^= $u;
        }
        $output .= $t;
    }

    return substr($output, 0, $dk_len);
}

sub _random_b64 {
    my ($bytes) = @_;
    open my $fh, '<:raw', '/dev/urandom' or die "Unable to open random source.\n";
    read($fh, my $buf, $bytes) == $bytes or die "Unable to read random bytes.\n";
    close $fh;
    return encode_base64($buf, '');
}

sub _future_time {
    my ($days) = @_;
    my @t = gmtime(time + ($days * 24 * 60 * 60));
    return sprintf(
        '%04d-%02d-%02dT%02d:%02d:%02dZ',
        $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]
    );
}

sub _secure_eq {
    my ($a, $b) = @_;
    return 0 unless defined $a && defined $b;
    return 0 unless length($a) == length($b);
    my $diff = 0;
    for my $i (0 .. length($a) - 1) {
        $diff |= ord(substr($a, $i, 1)) ^ ord(substr($b, $i, 1));
    }
    return $diff == 0;
}

1;
