var FACE = {
  name: 'Eclipse',
  blurb: 'The sun is the hour hand and the moon the minute hand. Eleven times a day the moon passes over the sun: the sky goes dark, the stars come out and the corona shows.',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1},
  options: [
    {section: 'Eclipse'},
    {key: 'Theme', label: 'Sky', type: 'select', options: [[0, 'Follows the sun'], [1, 'Always night']]},
    {key: 'Opt1', label: 'The time in figures', type: 'toggle'},
    {key: 'Opt2', label: 'The next eclipse', type: 'toggle'}
  ]
};
