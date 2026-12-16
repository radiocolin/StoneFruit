var FACE = {
  name: 'Eclipse',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1},
  options: [
    {section: 'Eclipse'},
    {key: 'Theme', label: 'Sky', type: 'select', options: [[0, 'Follows the sun'], [1, 'Always night']]},
    {key: 'Opt1', label: 'The time in figures', type: 'toggle'},
    {key: 'Opt2', label: 'The next eclipse', type: 'toggle'}
  ]
};
