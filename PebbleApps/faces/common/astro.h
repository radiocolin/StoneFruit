// Low-precision astronomy for watchfaces: the Sun, the Moon and the planets,
// good to a fraction of a degree, a minute or two for rise and set. Angles in
// degrees, times as UTC seconds. PebbleOS apps have no libm: the trigonometry
// here is built on the SDK's lookup tables.
#pragma once
#include <pebble.h>

double astro_sin(double deg);
double astro_cos(double deg);
double astro_atan2(double y, double x);
double astro_asin(double x);
double astro_sqrt(double x);
double astro_wrap(double deg); // [0, 360)
double astro_floor(double x);

// Days since J2000.0 (2000-01-01 12:00 UTC).
double astro_days(time_t utc);
double astro_julian(time_t utc);

typedef struct {
  double ra, dec;  // equatorial
  double lon;      // ecliptic longitude
} AstroPos;

AstroPos astro_sun(double d);
AstroPos astro_moon(double d);
// Converts ecliptic coordinates to equatorial.
AstroPos astro_ecliptic(double d, double lon, double lat);

// Local sidereal time at a longitude (east positive).
double astro_lst(double d, double lon);
void astro_altaz(AstroPos p, double d, double lat, double lon, double *alt, double *az);

double astro_sun_alt(time_t utc, double lat, double lon);
double astro_moon_alt(time_t utc, double lat, double lon);

// 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter.
double astro_moon_phase(time_t utc);
// Fraction of the disc lit, 0-1.
double astro_moon_lit(time_t utc);
// When the phase next reaches a value (within the next ~30 days).
time_t astro_next_phase(time_t from, double phase);
const char *astro_phase_name(double phase);

typedef enum { AstroBodySun, AstroBodyMoon } AstroBody;
// The rise and set of the sun or moon in the 24 hours from `start`, 0 when
// there is none. The sun's rise and set are at -0.833 degrees; pass another
// altitude for twilight.
void astro_rise_set(AstroBody body, time_t start, double lat, double lon, double alt,
                    time_t *rise, time_t *set);
// The time the sun is highest in the 24 hours from `start`.
time_t astro_solar_noon(time_t start, double lon);
// Equation of time, minutes: apparent solar time minus mean solar time.
double astro_equation_of_time(double d);

// The planets, Mercury (0) to Neptune (7), Earth being 2.
typedef struct {
  const char *name;
  double au;      // mean distance from the Sun
  GColor color;
} AstroPlanet;
extern const AstroPlanet astro_planets[8];
// Heliocentric ecliptic longitude of a planet.
double astro_planet_lon(int planet, double d);
// The planet as seen from Earth (on the ecliptic).
AstroPos astro_planet_geo(int planet, double d);

// Days until the sun next reaches an ecliptic longitude.
double astro_days_until_sun_lon(double d, double lon);
