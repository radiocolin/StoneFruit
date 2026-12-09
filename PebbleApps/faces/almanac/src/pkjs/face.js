var FACE = {
  name: 'Almanac',
  blurb: 'The time, told: "It\'s almost twenty past ten on a cold, rainy Tuesday night. The sun rises in 8 hours. The moon is a waxing gibbous, 78% lit."',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, Opt3: 0, ShowDate: 0},
  health: true,
  options: [
    {section: 'Almanac'},
    {key: 'Theme', label: 'Page', type: 'select', options: [[0, 'Paper'], [1, 'Night']]},
    {key: 'Opt3', label: 'Exact time', type: 'toggle', note: 'Off, the time is told to the nearest five minutes.'},
    {key: 'Opt1', label: 'The moon', type: 'toggle'},
    {key: 'Opt2', label: 'The next equinox or solstice', type: 'toggle'}
  ]
};
