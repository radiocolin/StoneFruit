var FACE = {
  name: 'Luna',
  blurb: 'Tonight\'s moon, lit from where the sun is, with its seas and the earthshine on its dark side. South of the equator it turns over, as it does in your sky.',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, Opt3: 1},
  options: [
    {section: 'Luna'},
    {key: 'Theme', label: 'Moon', type: 'select', options: [[0, 'Silver'], [1, 'Harvest'], [2, 'Blood']]},
    {key: 'Opt1', label: 'Moonrise and moonset', type: 'toggle'},
    {key: 'Opt2', label: 'The next four phases', type: 'toggle'},
    {key: 'Opt3', label: 'Faint stars', type: 'toggle'}
  ]
};
