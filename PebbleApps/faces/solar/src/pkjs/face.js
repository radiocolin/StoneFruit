var FACE = {
  name: 'Solar',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1},
  health: true,
  options: [
    {section: 'Solar'},
    {key: 'Theme', label: 'Sky', type: 'select', options: [[0, 'Dark'], [1, 'Follows the sun']]},
    {key: 'Opt1', label: 'Sunrise and sunset', type: 'toggle'},
    {key: 'Opt2', label: 'Length of the day', type: 'toggle'}
  ]
};
