var FACE = {
  name: 'Planisphere',
  blurb: 'The sky over you right now, as if you lay on your back with your head to the north: the horizon is the rim, straight up is the middle.',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, Opt3: 0},
  options: [
    {section: 'Planisphere'},
    {key: 'Theme', label: 'Sky', type: 'select', options: [[0, 'Follows the sun'], [1, 'Always night']]},
    {key: 'Opt1', label: 'Constellations', type: 'toggle'},
    {key: 'Opt2', label: 'Planets', type: 'toggle'},
    {key: 'Opt3', label: 'Stars by day', type: 'toggle'}
  ]
};
