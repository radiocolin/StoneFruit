var FACE = {
  name: 'Gale',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, ShowWeather: 1},
  health: true,
  options: [
    {section: 'Gale'},
    {key: 'Theme', label: 'Look', type: 'select', options: [[0, 'Storm'], [1, 'Paper']]},
    {key: 'Opt1', label: 'Blow when you flick your wrist', type: 'toggle'},
    {key: 'Opt2', label: 'Compass', type: 'toggle'}
  ]
};
