var FACE = {
  name: 'Planisphere',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, Opt3: 0},
  options: [
    {section: 'Planisphere'},
    {key: 'Theme', label: 'Sky', type: 'select', options: [[0, 'Follows the sun'], [1, 'Always night']]},
    {key: 'Opt1', label: 'Constellations', type: 'toggle'},
    {key: 'Opt2', label: 'Planets', type: 'toggle'},
    {key: 'Opt3', label: 'Stars by day', type: 'toggle'}
  ]
};
