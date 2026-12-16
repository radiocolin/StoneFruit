var FACE = {
  name: 'Lido',
  tides: true,
  defaults: {Theme: 0, Opt1: 1},
  options: [
    {section: 'Lido'},
    {key: 'Theme', label: 'Light', type: 'select', options: [[0, 'Follows the sun'], [1, 'Always afternoon']]},
    {key: 'Opt1', label: 'The tide in words', type: 'toggle'}
  ]
};
