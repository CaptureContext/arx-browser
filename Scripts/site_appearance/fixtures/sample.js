// Each fixture marks what to measure with data-sample. A sample is a solid area, or for text a
// full-block glyph in the text's color. The runners read the points and sample the pixels there.
(() => {
	const collect = () => {
		const points = {};
		for (const element of document.querySelectorAll('[data-sample]')) {
			const box = element.getBoundingClientRect();
			points[element.dataset.sample] = [Math.round(box.left + box.width / 2), Math.round(box.top + box.height / 2)];
		}
		document.documentElement.dataset.points = JSON.stringify(points);
		return points;
	};
	window.__samplePoints = collect;
	addEventListener('load', collect);
})();
