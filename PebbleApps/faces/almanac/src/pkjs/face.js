var FACE = {
  name: 'Almanac',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, Opt3: 0, ShowDate: 0},
  health: true,
  options: [
    {section: 'Almanac'},
    {key: 'Theme', label: 'Page', type: 'select', options: [[0, 'Paper'], [1, 'Night']]},
    {key: 'Opt3', label: 'Exact time', type: 'toggle'},
    {key: 'Opt1', label: 'The moon', type: 'toggle'},
    {key: 'Opt2', label: 'The next equinox or solstice', type: 'toggle'}
  ]
};
