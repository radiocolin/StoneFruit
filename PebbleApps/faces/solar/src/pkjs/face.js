var FACE = {
  name: 'Solar',
  blurb: 'The sun\'s path through today, from midnight to midnight with noon in the middle. The line above the horizon is daylight.',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1},
  health: true,
  options: [
    {section: 'Solar'},
    {key: 'Theme', label: 'Sky', type: 'select', options: [[0, 'Dark'], [1, 'Follows the sun']]},
    {key: 'Opt1', label: 'Sunrise and sunset', type: 'toggle'},
    {key: 'Opt2', label: 'Length of the day', type: 'toggle'}
  ]
};
