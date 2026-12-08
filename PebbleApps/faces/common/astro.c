#include "astro.h"

#define DEG_TO_TRIG(d) ((int32_t)((d) * (TRIG_MAX_ANGLE / 360.0)))

double astro_floor(double x) {
  double i = (double)(int64_t)x;
  return (x < i) ? i - 1 : i;
}

double astro_wrap(double deg) {
  return deg - 360.0 * astro_floor(deg / 360.0);
}

static double prv_trig(int32_t (*fn)(int32_t), double deg) {
  // Interpolated between table entries, for smooth curves.
  double a = astro_wrap(deg) * (TRIG_MAX_ANGLE / 360.0);
  int32_t i = (int32_t)a;
  double f = a - i;
  double v0 = fn(i), v1 = fn(i + 1);
  return (v0 + (v1 - v0) * f) / TRIG_MAX_RATIO;
}

double astro_sin(double deg) { return prv_trig(sin_lookup, deg); }
double astro_cos(double deg) { return prv_trig(cos_lookup, deg); }

double astro_atan2(double y, double x) {
  double m = (y < 0 ? -y : y) > (x < 0 ? -x : x) ? (y < 0 ? -y : y) : (x < 0 ? -x : x);
  if (m == 0) return 0;
  int16_t yi = (int16_t)(y / m * 32000), xi = (int16_t)(x / m * 32000);
  double a = atan2_lookup(yi, xi) * 360.0 / TRIG_MAX_ANGLE;
  return a > 180 ? a - 360 : a;
}

double astro_sqrt(double x) {
  if (x <= 0) return 0;
  double r = x > 1 ? x / 2 : 1;
  for (int i = 0; i < 30; i++) {
    double n = 0.5 * (r + x / r);
    if (n == r) break;
    r = n;
  }
  return r;
}

double astro_asin(double x) {
  if (x > 1) x = 1;
  if (x < -1) x = -1;
  return astro_atan2(x, astro_sqrt(1 - x * x));
}

double astro_days(time_t utc) { return (utc - 946728000) / 86400.0; }
double astro_julian(time_t utc) { return astro_days(utc) + 2451545.0; }

static double prv_obliquity(double d) { return 23.439 - 0.0000004 * d; }

AstroPos astro_ecliptic(double d, double lon, double lat) {
  double e = prv_obliquity(d);
  double sl = astro_sin(lon), cl = astro_cos(lon), sb = astro_sin(lat), cb = astro_cos(lat);
  double se = astro_sin(e), ce = astro_cos(e);
  AstroPos p;
  p.ra = astro_wrap(astro_atan2(sl * ce * cb - sb * se, cl * cb));
  p.dec = astro_asin(sb * ce + cb * se * sl);
  p.lon = astro_wrap(lon);
  return p;
}

AstroPos astro_sun(double d) {
  double g = astro_wrap(357.529 + 0.98560028 * d);
  double q = astro_wrap(280.459 + 0.98564736 * d);
  double l = q + 1.915 * astro_sin(g) + 0.020 * astro_sin(2 * g);
  return astro_ecliptic(d, l, 0);
}

AstroPos astro_moon(double d) {
  double t = d / 36525.0;
  double l = 218.32 + 481267.881 * t + 6.29 * astro_sin(134.9 + 477198.85 * t) -
             1.27 * astro_sin(259.2 - 413335.38 * t) + 0.66 * astro_sin(235.7 + 890534.23 * t) +
             0.21 * astro_sin(269.9 + 954397.70 * t) - 0.19 * astro_sin(357.5 + 35999.05 * t) -
             0.11 * astro_sin(186.6 + 966404.05 * t);
  double b = 5.13 * astro_sin(93.3 + 483202.03 * t) + 0.28 * astro_sin(228.2 + 960400.87 * t) -
             0.28 * astro_sin(318.3 + 6003.18 * t) - 0.17 * astro_sin(217.6 - 407332.20 * t);
  return astro_ecliptic(d, l, b);
}

double astro_lst(double d, double lon) {
  return astro_wrap(280.46061837 + 360.98564736629 * d + lon);
}

void astro_altaz(AstroPos p, double d, double lat, double lon, double *alt, double *az) {
  double h = astro_lst(d, lon) - p.ra;
  double sa = astro_sin(lat) * astro_sin(p.dec) + astro_cos(lat) * astro_cos(p.dec) * astro_cos(h);
  if (alt) *alt = astro_asin(sa);
  if (az) {
    double y = -astro_sin(h) * astro_cos(p.dec);
    double x = astro_sin(p.dec) * astro_cos(lat) - astro_cos(p.dec) * astro_sin(lat) * astro_cos(h);
    *az = astro_wrap(astro_atan2(y, x));
  }
}

double astro_sun_alt(time_t utc, double lat, double lon) {
  double d = astro_days(utc), alt;
  astro_altaz(astro_sun(d), d, lat, lon, &alt, NULL);
  return alt;
}

double astro_moon_alt(time_t utc, double lat, double lon) {
  double d = astro_days(utc), alt;
  astro_altaz(astro_moon(d), d, lat, lon, &alt, NULL);
  return alt;
}

double astro_moon_phase(time_t utc) {
  double d = astro_days(utc);
  return astro_wrap(astro_moon(d).lon - astro_sun(d).lon) / 360.0;
}

double astro_moon_lit(time_t utc) {
  return (1 - astro_cos(astro_moon_phase(utc) * 360)) / 2;
}

time_t astro_next_phase(time_t from, double phase) {
  // The phase advances about 12.2 degrees a day: step to it, then refine.
  time_t t = from;
  for (int i = 0; i < 8; i++) {
    double ahead = astro_wrap((phase - astro_moon_phase(t)) * 360);
    if (i > 0 && ahead > 180) ahead -= 360;  // overshot it
    t += (time_t)(ahead / 12.19 * 86400);
    if (ahead < 0.01 && ahead > -0.01) break;
  }
  return t;
}

const char *astro_phase_name(double p) {
  if (p < 0.02 || p >= 0.98) return "New Moon";
  if (p < 0.23) return "Waxing Crescent";
  if (p < 0.27) return "First Quarter";
  if (p < 0.48) return "Waxing Gibbous";
  if (p < 0.52) return "Full Moon";
  if (p < 0.73) return "Waning Gibbous";
  if (p < 0.77) return "Last Quarter";
  return "Waning Crescent";
}

void astro_rise_set(AstroBody body, time_t start, double lat, double lon, double alt,
                    time_t *rise, time_t *set) {
  double (*fn)(time_t, double, double) = body == AstroBodySun ? astro_sun_alt : astro_moon_alt;
  const int step = 1800;
  *rise = *set = 0;
  double prev = fn(start, lat, lon) - alt;
  for (int s = step; s <= 86400; s += step) {
    time_t t = start + s;
    double now = fn(t, lat, lon) - alt;
    if ((prev < 0) != (now < 0)) {
      // Refine the crossing by bisection.
      time_t a = t - step, b = t;
      double fa = prev;
      for (int i = 0; i < 8; i++) {
        time_t m = a + (b - a) / 2;
        double fm = fn(m, lat, lon) - alt;
        if ((fa < 0) == (fm < 0)) { a = m; fa = fm; } else { b = m; }
      }
      if (prev < 0 && !*rise) *rise = a + (b - a) / 2;
      if (prev >= 0 && !*set) *set = a + (b - a) / 2;
    }
    prev = now;
  }
}

double astro_equation_of_time(double d) {
  double g = astro_wrap(357.529 + 0.98560028 * d);
  double q = astro_wrap(280.459 + 0.98564736 * d);
  double ra = astro_sun(d).ra;
  double e = astro_wrap(q - ra + 180) - 180;
  (void)g;
  return e * 4;
}

time_t astro_solar_noon(time_t start, double lon) {
  // Mean noon at this longitude, corrected by the equation of time.
  time_t day = start - (start % 86400);
  for (int k = 0; k < 3; k++) {
    time_t noon = day + (time_t)((12 - lon / 15) * 3600);
    noon -= (time_t)(astro_equation_of_time(astro_days(noon)) * 60);
    if (noon >= start && noon < start + 86400) return noon;
    day += 86400;
  }
  return start + 43200;
}

// Mean elements at J2000: longitude, daily motion, eccentricity, longitude of perihelion.
static const double s_elements[8][4] = {
  {252.25, 4.092339, 0.2056, 77.46},  {181.98, 1.602131, 0.0068, 131.60},
  {100.46, 0.985609, 0.0167, 102.94}, {355.45, 0.524033, 0.0934, 336.04},
  {34.40, 0.083086, 0.0484, 14.75},   {49.94, 0.033460, 0.0539, 92.43},
  {313.23, 0.011733, 0.0473, 170.96}, {304.88, 0.005981, 0.0086, 44.97},
};

const AstroPlanet astro_planets[8] = {
  {"Mercury", 0.387, {.argb = GColorLightGrayARGB8}},
  {"Venus", 0.723, {.argb = GColorPastelYellowARGB8}},
  {"Earth", 1.0, {.argb = GColorVividCeruleanARGB8}},
  {"Mars", 1.524, {.argb = GColorOrangeARGB8}},
  {"Jupiter", 5.203, {.argb = GColorRajahARGB8}},
  {"Saturn", 9.537, {.argb = GColorChromeYellowARGB8}},
  {"Uranus", 19.19, {.argb = GColorCelesteARGB8}},
  {"Neptune", 30.07, {.argb = GColorPictonBlueARGB8}},
};

double astro_planet_lon(int planet, double d) {
  const double *e = s_elements[planet];
  double l = e[0] + e[1] * d;
  double m = l - e[3];
  return astro_wrap(l + (2 * e[2] * astro_sin(m) + 1.25 * e[2] * e[2] * astro_sin(2 * m)) * 57.2958);
}

AstroPos astro_planet_geo(int planet, double d) {
  double lp = astro_planet_lon(planet, d), le = astro_planet_lon(2, d);
  double rp = astro_planets[planet].au, re = 1.0;
  double x = rp * astro_cos(lp) - re * astro_cos(le);
  double y = rp * astro_sin(lp) - re * astro_sin(le);
  return astro_ecliptic(d, astro_atan2(y, x), 0);
}

double astro_days_until_sun_lon(double d, double lon) {
  // The sun's speed varies through the year: step, then correct.
  double ahead = astro_wrap(lon - astro_sun(d).lon) / 0.9856;
  for (int i = 0; i < 4; i++) {
    double off = astro_wrap(lon - astro_sun(d + ahead).lon + 180) - 180;
    ahead += off / 0.9856;
  }
  return ahead;
}
