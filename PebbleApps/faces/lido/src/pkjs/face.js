var FACE = {
  name: 'Lido',
  blurb: 'A beach from above on a lazy afternoon. The sea comes in and goes out with the tide where you are; the sunbather\'s head points to the hour, the beach ball to the minute, and H and L on the rim are the next high and low tides. Inland, the tide is guessed from the moon.',
  tides: true,
  defaults: {Theme: 0, Opt1: 1},
  options: [
    {section: 'Lido'},
    {key: 'Theme', label: 'Light', type: 'select', options: [[0, 'Follows the sun'], [1, 'Always afternoon']]},
    {key: 'Opt1', label: 'The tide in words', type: 'toggle'}
  ]
};
