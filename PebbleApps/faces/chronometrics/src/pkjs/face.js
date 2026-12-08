var FACE = {
  name: 'Chronometrics',
  blurb: 'One moment, told eight ways: your time, Greenwich\'s, the sun\'s at your longitude, the stars\', Unix time, the Julian day, Swatch beats, and how far through the year and the day we are.',
  defaults: {Theme: 0, Opt1: 0, Opt2: 1},
  options: [
    {section: 'Chronometrics'},
    {key: 'Theme', label: 'Screen', type: 'select', options: [[0, 'Phosphor'], [1, 'Amber'], [2, 'Ice']]},
    {key: 'Opt1', label: 'Seconds', type: 'toggle', note: 'Uses more battery.'},
    {key: 'Opt2', label: 'Progress bars', type: 'toggle'}
  ]
};
