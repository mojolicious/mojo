package Mojo::HTTP::Status;
use Mojo::Base 'Exporter', -strict;

my %CODES = (
  # 1xx Informational
  CONTINUE                        => 100,
  SWITCHING_PROTOCOLS             => 101,
  PROCESSING                      => 102,
  EARLY_HINTS                     => 103,

  # 2xx Success
  OK                              => 200,
  CREATED                         => 201,
  ACCEPTED                        => 202,
  NON_AUTHORITATIVE_INFORMATION   => 203,
  NO_CONTENT                      => 204,
  RESET_CONTENT                   => 205,
  PARTIAL_CONTENT                 => 206,
  MULTI_STATUS                    => 207,
  ALREADY_REPORTED                => 208,
  IM_USED                         => 226,

  # 3xx Redirection
  MULTIPLE_CHOICES                => 300,
  MOVED_PERMANENTLY               => 301,
  FOUND                           => 302,
  SEE_OTHER                       => 303,
  NOT_MODIFIED                    => 304,
  USE_PROXY                       => 305,
  TEMPORARY_REDIRECT              => 307,
  PERMANENT_REDIRECT              => 308,

  # 4xx Client error
  BAD_REQUEST                     => 400,
  UNAUTHORIZED                    => 401,
  PAYMENT_REQUIRED                => 402,
  FORBIDDEN                       => 403,
  NOT_FOUND                       => 404,
  METHOD_NOT_ALLOWED              => 405,
  NOT_ACCEPTABLE                  => 406,
  PROXY_AUTHENTICATION_REQUIRED   => 407,
  REQUEST_TIMEOUT                 => 408,
  CONFLICT                        => 409,
  GONE                            => 410,
  LENGTH_REQUIRED                 => 411,
  PRECONDITION_FAILED             => 412,
  CONTENT_TOO_LARGE               => 413,
  URI_TOO_LONG                    => 414,
  UNSUPPORTED_MEDIA_TYPE          => 415,
  RANGE_NOT_SATISFIABLE           => 416,
  EXPECTATION_FAILED              => 417,
  IM_A_TEAPOT                     => 418,
  MISDIRECTED_REQUEST             => 421,
  UNPROCESSABLE_CONTENT           => 422,
  LOCKED                          => 423,
  FAILED_DEPENDENCY               => 424,
  TOO_EARLY                       => 425,
  UPGRADE_REQUIRED                => 426,
  PRECONDITION_REQUIRED           => 428,
  TOO_MANY_REQUESTS               => 429,
  REQUEST_HEADER_FIELDS_TOO_LARGE => 431,
  UNAVAILABLE_FOR_LEGAL_REASONS   => 451,

  # 5xx Server error
  INTERNAL_SERVER_ERROR           => 500,
  NOT_IMPLEMENTED                 => 501,
  BAD_GATEWAY                     => 502,
  SERVICE_UNAVAILABLE             => 503,
  GATEWAY_TIMEOUT                 => 504,
  HTTP_VERSION_NOT_SUPPORTED      => 505,
  VARIANT_ALSO_NEGOTIATES         => 506,
  INSUFFICIENT_STORAGE            => 507,
  LOOP_DETECTED                   => 508,
  NOT_EXTENDED                    => 510,
  NETWORK_AUTHENTICATION_REQUIRED => 511,
);

# Aliases for names changed in RFC 9110
my %ALIASES = (
  PAYLOAD_TOO_LARGE        => 413,
  REQUEST_ENTITY_TOO_LARGE => 413,
  UNPROCESSABLE_ENTITY     => 422,
  REQUESTED_RANGE_NOT_SATISFIABLE => 416,
);

use constant ();
my %ALL = (%CODES, %ALIASES);
constant->import("HTTP_$_" => $ALL{$_}) for keys %ALL;

our @EXPORT_OK = ('status_name', map {"HTTP_$_"} keys %ALL);
our %EXPORT_TAGS = (all => \@EXPORT_OK);

my %NAME = reverse %CODES;
sub status_name { $NAME{shift()} }

1;


=encoding utf8

=head1 NAME

Mojo::HTTP::Status - Named constants for HTTP status codes

=head1 SYNOPSIS

  use Mojo::HTTP::Status qw(:all);

  # Controller
  $c->render(json => $item, status => HTTP_CREATED);
  $c->rendered(HTTP_NO_CONTENT);

  # Test::Mojo
  $t->post_ok('/items' => json => {name => 'x'})->status_is(HTTP_CREATED);

  # Reverse lookup
  say status_name(404);    # NOT_FOUND

=head1 DESCRIPTION

L<Mojo::HTTP::Status> exports a constant for every status code in the IANA
HTTP Status Code Registry, so you can write C<HTTP_CREATED> instead of C<201>.
Constants are resolved at compile time, and a misspelled name is a compile
error under L<strict>.

Names follow the pattern C<HTTP_> plus the upper-cased reason phrase with
spaces replaced by underscores.

=head1 EXPORTS

Nothing is exported by default. Import single names, or everything with
C<:all>.

=head2 1xx Informational

HTTP_CONTINUE (100), HTTP_SWITCHING_PROTOCOLS (101), HTTP_PROCESSING (102),
HTTP_EARLY_HINTS (103)

=head2 2xx Success

HTTP_OK (200), HTTP_CREATED (201), HTTP_ACCEPTED (202),
HTTP_NON_AUTHORITATIVE_INFORMATION (203), HTTP_NO_CONTENT (204),
HTTP_RESET_CONTENT (205), HTTP_PARTIAL_CONTENT (206), HTTP_MULTI_STATUS (207),
HTTP_ALREADY_REPORTED (208), HTTP_IM_USED (226)

=head2 3xx Redirection

HTTP_MULTIPLE_CHOICES (300), HTTP_MOVED_PERMANENTLY (301), HTTP_FOUND (302),
HTTP_SEE_OTHER (303), HTTP_NOT_MODIFIED (304), HTTP_USE_PROXY (305),
HTTP_TEMPORARY_REDIRECT (307), HTTP_PERMANENT_REDIRECT (308)

=head2 4xx Client error

HTTP_BAD_REQUEST (400), HTTP_UNAUTHORIZED (401), HTTP_PAYMENT_REQUIRED (402),
HTTP_FORBIDDEN (403), HTTP_NOT_FOUND (404), HTTP_METHOD_NOT_ALLOWED (405),
HTTP_NOT_ACCEPTABLE (406), HTTP_PROXY_AUTHENTICATION_REQUIRED (407),
HTTP_REQUEST_TIMEOUT (408), HTTP_CONFLICT (409), HTTP_GONE (410),
HTTP_LENGTH_REQUIRED (411), HTTP_PRECONDITION_FAILED (412),
HTTP_CONTENT_TOO_LARGE (413), HTTP_URI_TOO_LONG (414),
HTTP_UNSUPPORTED_MEDIA_TYPE (415), HTTP_RANGE_NOT_SATISFIABLE (416),
HTTP_EXPECTATION_FAILED (417), HTTP_IM_A_TEAPOT (418),
HTTP_MISDIRECTED_REQUEST (421), HTTP_UNPROCESSABLE_CONTENT (422),
HTTP_LOCKED (423), HTTP_FAILED_DEPENDENCY (424), HTTP_TOO_EARLY (425),
HTTP_UPGRADE_REQUIRED (426), HTTP_PRECONDITION_REQUIRED (428),
HTTP_TOO_MANY_REQUESTS (429), HTTP_REQUEST_HEADER_FIELDS_TOO_LARGE (431),
HTTP_UNAVAILABLE_FOR_LEGAL_REASONS (451)

=head2 5xx Server error

HTTP_INTERNAL_SERVER_ERROR (500), HTTP_NOT_IMPLEMENTED (501),
HTTP_BAD_GATEWAY (502), HTTP_SERVICE_UNAVAILABLE (503),
HTTP_GATEWAY_TIMEOUT (504), HTTP_HTTP_VERSION_NOT_SUPPORTED (505),
HTTP_VARIANT_ALSO_NEGOTIATES (506), HTTP_INSUFFICIENT_STORAGE (507),
HTTP_LOOP_DETECTED (508), HTTP_NOT_EXTENDED (510, obsoleted),
HTTP_NETWORK_AUTHENTICATION_REQUIRED (511)

=head2 Aliases

Older names from before RFC 9110 are kept for compatibility:
HTTP_PAYLOAD_TOO_LARGE and HTTP_REQUEST_ENTITY_TOO_LARGE (413),
HTTP_REQUESTED_RANGE_NOT_SATISFIABLE (416), HTTP_UNPROCESSABLE_ENTITY (422).

=head1 FUNCTIONS

=head2 status_name

  my $name = status_name(404);

Returns the constant name without the C<HTTP_> prefix for a status code, or
C<undef> if the code is unknown. Aliases are not returned.

=head1 SEE ALSO

L<Mojolicious>, L<Mojolicious::Guides>, L<https://mojolicious.org>,
L<https://www.iana.org/assignments/http-status-codes>.

=cut
