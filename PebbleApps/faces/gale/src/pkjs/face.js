var FACE = {
  name: 'Gale',
  blurb: 'The wind where you are, as streaks blowing across the face: as fast, as long and as fierce in colour as the wind is strong, named on the Beaufort scale.',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, ShowWeather: 1},
  health: true,
  options: [
    {section: 'Gale'},
    {key: 'Theme', label: 'Look', type: 'select', options: [[0, 'Storm'], [1, 'Paper']]},
    {key: 'Opt1', label: 'Blow when you flick your wrist', type: 'toggle'},
    {key: 'Opt2', label: 'Compass', type: 'toggle'}
  ]
};
