// MARK: - Agents' script (DEV-1373)

/// The script behind agents' reads and actions on a WebKit page: `browser_inspect`, `browser_read`
/// and `browser_find`, clicks, typing, key presses, form state, hover, drag, uploads and scrolling.
/// It runs in Arx's own world (`WebKitPage.scriptWorld`), so the page's scripts can't see or
/// redefine it.
///
/// It keeps Chromium's inspector contract (`Packages/engine/Native/inspection/README.md`) as far
/// as a script can:
/// - Nodes project in one fixed order with the same roles, a document counts at most 16384 of
///   them, and windows of one DOM version concatenate. A window ends early, rather than failing,
///   when its text, references or output would pass their budgets.
/// - References are random tokens bound to the scope, the snapshot, the document and its DOM
///   version, and expire after 30 seconds. A newer read retires the scope's older references,
///   and any DOM mutation retires them all. Every action but a hover uses its snapshot up.
/// - Password and former password controls are never projected, their values are never read,
///   and nothing acts on them. Text inside form controls, editable regions and canvases is left
///   out, and names are only an element's own `aria-label`, `alt` or `title`, or a button's words.
/// - Each child frame runs the script in its own document (DEV-1375): an iframe's node names the
///   frame it shows, and a read with that frame ID reads it, cross-origin ones included. Points and
///   bounds there are in the frame's own viewport.
///
/// Events it dispatches are untrusted: a page that checks `isTrusted` ignores them, and nothing
/// gets the user activation a real click or key gives. Typing goes through the editing commands,
/// so the page sees `beforeinput` and `input` as for typed text.
internal enum WebKitPageAutomationScript {
	internal static let library: String = #"""
	globalThis.__arxAutomation ??= (() => {
		'use strict';
		const maximumTreeNodes = 16384;
		const maximumString = 4096;
		const maximumReferences = 256;
		const referenceLifetime = 30000;
		const encoder = new TextEncoder();
		const hex = (count) => Array.from(
			crypto.getRandomValues(new Uint8Array(count)),
			(byte) => byte.toString(16).padStart(2, '0')
		).join('');
		const state = {
			version: 0,
			documentID: hex(16),
			frameID: hex(16),
			scopes: new Map(),
			formerPasswords: new WeakSet(),
		};
		new MutationObserver((records) => {
			state.version += 1;
			for (const record of records) {
				if (record.attributeName === 'type' && String(record.oldValue).toLowerCase() === 'password') {
					state.formerPasswords.add(record.target);
				}
			}
		}).observe(document, {
			subtree: true, childList: true, attributes: true, characterData: true, attributeOldValue: true,
		});

		const bytes = (text) => encoder.encode(text).length;
		const truncate = (text, maximum) => {
			if (bytes(text) <= maximum) return text;
			let low = 0;
			let high = text.length;
			while (low < high) {
				const middle = (low + high + 1) >> 1;
				if (bytes(text.slice(0, middle)) <= maximum) low = middle; else high = middle - 1;
			}
			let result = text.slice(0, low);
			if (/[\uD800-\uDBFF]$/.test(result)) result = result.slice(0, -1);
			return result;
		};
		const collapse = (text) => text.replace(/[\t\n\f\r ]+/g, ' ').trim();
		const composedParent = (node) => node.parentNode instanceof ShadowRoot ? node.parentNode.host : node.parentNode;
		const tag = (node) => node && node.nodeType === 1 ? node.localName : '';

		const isPasswordElement = (element) => tag(element) === 'input'
			&& (String(element.type).toLowerCase() === 'password' || state.formerPasswords.has(element));
		const inPassword = (node) => {
			for (let current = node, depth = 0; current && depth < 1024; current = composedParent(current), depth += 1) {
				if (current.nodeType === 1 && isPasswordElement(current)) return true;
			}
			return false;
		};
		const formControls = new Set(['input', 'textarea', 'select', 'button', 'output']);
		const textIsSafe = (node) => {
			for (let current = composedParent(node), depth = 0; current && depth < 1024; current = composedParent(current), depth += 1) {
				if (current.nodeType !== 1) continue;
				if (isPasswordElement(current) || formControls.has(tag(current)) || tag(current) === 'canvas') return false;
				if (current.isContentEditable) return false;
			}
			return true;
		};
		const rememberPasswords = () => {
			for (const input of document.querySelectorAll('input')) {
				if (String(input.type).toLowerCase() === 'password') state.formerPasswords.add(input);
			}
		};

		const textInputTypes = new Set(['text', 'search', 'email', 'url', 'tel', 'number', '']);
		const isTextField = (element) => (tag(element) === 'input' && textInputTypes.has(String(element.getAttribute('type') || '').toLowerCase()))
			|| tag(element) === 'textarea';
		const isEditableRoot = (element) => element.isContentEditable
			&& !(element.parentElement && element.parentElement.isContentEditable);

		const sensitiveAutocomplete = (value) => String(value || '').toLowerCase().split(/\s+/)
			.some((token) => token.startsWith('cc-') || token === 'one-time-code'
				|| token === 'current-password' || token === 'new-password');

		const ariaRoles = {
			alert: 'alert', alertdialog: 'alertDialog', application: 'application', article: 'article',
			banner: 'banner', blockquote: 'blockquote', button: 'button', cell: 'cell', checkbox: 'checkBox',
			code: 'code', columnheader: 'columnHeader', combobox: 'comboBoxGrouping', complementary: 'complementary',
			contentinfo: 'contentInfo', definition: 'definition', dialog: 'dialog', document: 'document',
			feed: 'feed', figure: 'figure', form: 'form', grid: 'grid', gridcell: 'cell', group: 'group',
			heading: 'heading', img: 'image', image: 'image', link: 'link', list: 'list', listbox: 'listBox',
			listitem: 'listItem', log: 'log', main: 'main', marquee: 'marquee', math: 'math', menu: 'menu',
			menubar: 'menuBar', menuitem: 'menuItem', menuitemcheckbox: 'menuItemCheckBox',
			menuitemradio: 'menuItemRadio', meter: 'meter', navigation: 'navigation', note: 'note',
			option: 'listBoxOption', paragraph: 'paragraph', progressbar: 'progressIndicator', radio: 'radioButton',
			radiogroup: 'radioGroup', region: 'region', row: 'row', rowgroup: 'rowGroup', rowheader: 'rowHeader',
			scrollbar: 'scrollBar', search: 'search', searchbox: 'searchBox', separator: 'splitter',
			slider: 'slider', spinbutton: 'spinButton', status: 'status', switch: 'switch', tab: 'tab',
			table: 'table', tablist: 'tabList', tabpanel: 'tabPanel', term: 'term', textbox: 'textField',
			timer: 'timer', toolbar: 'toolbar', tooltip: 'tooltip', tree: 'tree', treegrid: 'treeGrid',
			treeitem: 'treeItem',
		};
		const tagRoles = {
			article: 'article', aside: 'complementary', blockquote: 'blockquote', button: 'button',
			canvas: 'canvas', code: 'code', dd: 'definition', details: 'details', dialog: 'dialog',
			dl: 'descriptionList', dt: 'term', em: 'emphasis', fieldset: 'group', figcaption: 'figcaption',
			figure: 'figure', footer: 'contentInfo', form: 'form', h1: 'heading', h2: 'heading', h3: 'heading',
			h4: 'heading', h5: 'heading', h6: 'heading', header: 'banner', hr: 'splitter', iframe: 'iframe',
			frame: 'iframe', label: 'labelText', legend: 'legend', li: 'listItem', main: 'main', mark: 'mark',
			meter: 'meter', nav: 'navigation', ol: 'list', p: 'paragraph', pre: 'pre',
			progress: 'progressIndicator', strong: 'strong', summary: 'disclosureTriangle', table: 'table',
			td: 'cell', textarea: 'textField', th: 'columnHeader', time: 'time', tr: 'row', ul: 'list',
			video: 'video', audio: 'audio', embed: 'embeddedObject', object: 'embeddedObject',
		};
		const inputRoles = {
			button: 'button', submit: 'button', reset: 'button', image: 'button', file: 'button',
			checkbox: 'checkBox', radio: 'radioButton', range: 'slider', number: 'spinButton', search: 'searchBox',
			color: 'colorWell', date: 'date', 'datetime-local': 'dateTime', time: 'inputTime', month: 'date',
			week: 'date',
		};
		const roleOf = (element) => {
			const explicit = String(element.getAttribute('role') || '').trim().toLowerCase().split(/\s+/)[0];
			if (explicit === 'none' || explicit === 'presentation' || explicit === 'generic') return null;
			if (explicit && ariaRoles[explicit]) return ariaRoles[explicit];
			const name = tag(element);
			if (name === 'a' || name === 'area') return element.hasAttribute('href') ? 'link' : null;
			if (name === 'input') {
				const type = String(element.getAttribute('type') || 'text').toLowerCase();
				if (type === 'hidden') return null;
				if (inputRoles[type]) return inputRoles[type];
				return element.hasAttribute('list') ? 'textFieldWithComboBox' : 'textField';
			}
			if (name === 'select') return element.multiple || element.size > 1 ? 'listBox' : 'comboBoxSelect';
			if (name === 'img') return element.getAttribute('alt') === '' ? null : 'image';
			if (name === 'section') return element.hasAttribute('aria-label') || element.hasAttribute('aria-labelledby') ? 'region' : null;
			if (name === 'svg') return element.hasAttribute('aria-label') ? 'image' : null;
			if (tagRoles[name]) return tagRoles[name];
			if (isEditableRoot(element)) return 'textField';
			return null;
		};
		const naturallyFocusable = (element) => {
			const name = tag(element);
			if ((name === 'a' || name === 'area') && element.hasAttribute('href')) return true;
			if (name === 'input') return String(element.type).toLowerCase() !== 'hidden' && !element.disabled;
			if (name === 'button' || name === 'select' || name === 'textarea') return !element.disabled;
			if (name === 'summary') return true;
			if ((name === 'audio' || name === 'video') && element.hasAttribute('controls')) return true;
			return isEditableRoot(element);
		};
		const foreignBoundaries = new Set(['iframe', 'frame', 'fencedframe', 'canvas', 'embed', 'object']);
		const isFocusable = (element) => !foreignBoundaries.has(tag(element))
			&& !element.closest('[inert]')
			&& (element.hasAttribute('tabindex') || naturallyFocusable(element));
		const ownName = (element) => {
			if (element.hasAttribute('aria-labelledby')) return '';
			const label = element.getAttribute('aria-label');
			if (label && label.trim()) return label;
			const name = tag(element);
			if (name === 'img' || name === 'area' || (name === 'input' && String(element.type).toLowerCase() === 'image')) {
				const alt = element.getAttribute('alt');
				if (alt && alt.trim()) return alt;
			}
			const title = element.getAttribute('title');
			if (title && title.trim() && !collapse(element.textContent || '')) return title;
			return '';
		};
		const buttonText = (node, depth, parts) => {
			if (depth > 16) return;
			for (const child of node.childNodes) {
				if (child.nodeType === 3) { parts.push(child.nodeValue || ''); continue; }
				if (child.nodeType !== 1) continue;
				const style = getComputedStyle(child);
				if (child.getAttribute('aria-hidden') === 'true' || child.hasAttribute('hidden')
					|| style.display === 'none' || style.visibility === 'hidden') continue;
				if (isPasswordElement(child) || formControls.has(tag(child)) || child.isContentEditable
					|| tag(child) === 'canvas') continue;
				const flows = style.display.startsWith('inline') || style.display === 'contents';
				if (!flows || tag(child) === 'br') parts.push(' ');
				buttonText(child, depth + 1, parts);
				if (!flows) parts.push(' ');
			}
		};
		const buttonLabel = (element) => {
			if (element.hasAttribute('aria-label') || element.hasAttribute('aria-labelledby')) return '';
			const name = tag(element);
			if (name === 'input') {
				const type = String(element.type).toLowerCase();
				if (type !== 'submit' && type !== 'button' && type !== 'reset') return '';
				return truncate(collapse(element.getAttribute('value') || ''), 256);
			}
			if (name !== 'button') return '';
			const parts = [];
			buttonText(element, 0, parts);
			return truncate(collapse(parts.join('')), 256);
		};
		// A form control's label (DEV-1061, DEV-1561), as the Chromium inspector reads it: the words
		// of the elements its aria-labelledby names or, without one, of its <label> elements (a
		// wrapping label and every label whose for= names it), read from the DOM as a button's
		// words are, so nested controls, hidden text and password ancestry stay out. A
		// label-wrapped file input, as a "drop files here" area, gets the label's visible words.
		const isLabelable = (element) => formControls.has(tag(element))
			&& !(tag(element) === 'input' && String(element.getAttribute('type') || '').toLowerCase() === 'hidden');
		const firstLabelable = (label) => {
			const pending = [label];
			let visited = 0;
			while (pending.length && visited < 256) {
				const parent = pending.pop();
				const children = [];
				for (const child of parent.childNodes) {
					if (visited >= 256) break;
					visited += 1;
					if (child.nodeType === 1 && isLabelable(child)) return child;
					children.push(child);
				}
				for (let index = children.length - 1; index >= 0; index -= 1) pending.push(children[index]);
			}
			return null;
		};
		const labelSourceIsSafe = (source) => {
			for (let current = source, depth = 0; current && depth < 1024; current = composedParent(current), depth += 1) {
				if (current.nodeType !== 1) continue;
				if (isPasswordElement(current) || formControls.has(tag(current)) || tag(current) === 'canvas'
					|| current.isContentEditable) return false;
			}
			return true;
		};
		const controlLabel = (element) => {
			if (!isLabelable(element) || element.isContentEditable || inPassword(element)
				|| element.hasAttribute('aria-label')) return '';
			const parts = [];
			let sources = 0;
			const append = (source) => {
				if (!source || ++sources > 16 || !labelSourceIsSafe(source)) return;
				parts.push(' ');
				buttonText(source, 0, parts);
			};
			const labelledby = element.getAttribute('aria-labelledby');
			if (labelledby) {
				for (const id of labelledby.split(/[\t\n\f\r ]+/)) {
					if (!id) continue;
					const source = document.getElementById(id);
					if (source && source !== element) append(source);
				}
			} else {
				// The nearest wrapping <label> without for= labels its first labelable element.
				const wrapper = element.parentElement ? element.parentElement.closest('label') : null;
				if (wrapper && !wrapper.hasAttribute('for') && firstLabelable(wrapper) === element) append(wrapper);
				// A label's for= names the first element with that ID.
				const id = element.getAttribute('id');
				if (id && document.getElementById(id) === element) {
					let scanned = 0;
					for (const label of document.getElementsByTagName('label')) {
						if (scanned >= 256) break;
						scanned += 1;
						if (label.getAttribute('for') === id) append(label);
					}
				}
			}
			return truncate(collapse(parts.join('')), 256);
		};
		const formValue = (element) => {
			const name = tag(element);
			if (!formControls.has(name) || name === 'button' || name === 'output' || inPassword(element)) return null;
			if (sensitiveAutocomplete(element.getAttribute('autocomplete'))) return null;
			if (name === 'input') {
				const type = String(element.type).toLowerCase();
				if (type === 'file' || type === 'hidden' || type === 'password') return null;
				if (type === 'checkbox' || type === 'radio') return { checked: element.checked };
			}
			return { value: truncate(String(element.value), maximumString) };
		};
		const skippedTags = new Set(['head', 'script', 'style', 'noscript', 'template', 'meta', 'link', 'title', 'base']);
		const childrenOf = (element) => {
			if (element.shadowRoot) return Array.from(element.shadowRoot.childNodes);
			if (tag(element) === 'slot') {
				const assigned = element.assignedNodes({ flatten: true });
				return assigned.length ? assigned : Array.from(element.childNodes);
			}
			return Array.from(element.childNodes);
		};

		// The frame's place in the page's frame tree: its index in each parent's `frames` from the
		// top, joined with dots; empty for the main frame. Reading a parent's `frames` is allowed
		// across origins.
		const framePath = () => {
			const path = [];
			for (let view = window, depth = 0; view !== view.parent && depth < 32; view = view.parent, depth += 1) {
				path.unshift(Array.prototype.indexOf.call(view.parent, view));
			}
			return path.join('.');
		};
		const childFramePath = (element) => {
			const index = Array.prototype.indexOf.call(window, element.contentWindow);
			if (index < 0) return null;
			const own = framePath();
			return own ? own + '.' + index : String(index);
		};

		const inspect = (command) => {
			state.scopes.delete(command.scope);
			if (!document.documentElement) return { f: 'notReady' };
			if (command.frameID && command.frameID !== state.frameID) return { f: 'staleTarget' };
			rememberPasswords();
			const version = state.version;
			const start = command.windowStart;
			const end = start + command.maximumNodes;
			const zoom = command.zoom > 0 ? command.zoom : 1;
			const nodes = [];
			const references = new Map();
			let textBytes = 0;
			let outputBytes = 1024;
			let projected = 0;
			let closed = false;
			const add = (parent, entry, element) => {
				const index = projected;
				projected += 1;
				if (projected > maximumTreeNodes) throw new RangeError('limit');
				if (closed || index < start || index >= end) return index;
				const node = { index, role: entry.role };
				if (entry.frame) node.frame = entry.frame;
				if (parent >= 0) node.parent = parent;
				let text = 0;
				for (const key of ['name', 'text']) {
					if (entry[key]) { node[key] = truncate(entry[key], maximumString); text += bytes(node[key]); }
				}
				let reference = null;
				if (element && command.formValues) {
					const value = formValue(element);
					if (value && 'checked' in value) node.checked = value.checked;
					if (value && 'value' in value) { node.value = value.value; text += bytes(value.value); }
				}
				if (element && entry.focusable) reference = hex(16);
				if (element && command.bounds) {
					const box = element.getBoundingClientRect();
					if (box.width > 0 && box.height > 0) {
						const x = Math.floor(box.left * zoom);
						const y = Math.floor(box.top * zoom);
						node.bounds = {
							x, y,
							width: Math.ceil(box.right * zoom) - x,
							height: Math.ceil(box.bottom * zoom) - y,
						};
					}
				}
				const output = 256 + text * 2;
				if (textBytes + text > command.maximumTextBytes || outputBytes + output > command.maximumOutputBytes
					|| (reference && references.size >= maximumReferences)) {
					if (nodes.length === 0) throw new RangeError('limit');
					closed = true;
					return index;
				}
				textBytes += text;
				outputBytes += output;
				if (reference) {
					node.reference = reference;
					references.set(reference, new WeakRef(element));
				}
				nodes.push(node);
				return index;
			};

			const root = add(-1, { role: 'rootWebArea' }, null);
			const pending = [];
			const body = document.body || document.documentElement;
			for (const child of childrenOf(body).reverse()) pending.push([child, root]);
			while (pending.length) {
				const [node, parent] = pending.pop();
				if (node.nodeType === 3) {
					const text = collapse(node.nodeValue || '');
					if (text && textIsSafe(node)) add(parent, { role: 'staticText', text }, null);
					continue;
				}
				if (node.nodeType !== 1) continue;
				const element = node;
				const name = tag(element);
				if (skippedTags.has(name) || isPasswordElement(element)) continue;
				if (element.getAttribute('aria-hidden') === 'true') continue;
				const style = getComputedStyle(element);
				if (style.display === 'none') continue;
				let next = parent;
				if (style.visibility !== 'hidden' && style.visibility !== 'collapse' && style.display !== 'contents') {
					const focusable = isFocusable(element);
					const label = ownName(element) || controlLabel(element) || buttonLabel(element);
					let role = roleOf(element);
					if (!role && (focusable || label)) role = 'genericContainer';
					let frame = null;
					if ((name === 'iframe' || name === 'frame') && command.frames) {
						const path = childFramePath(element);
						if (path !== null && typeof command.frames[path] === 'string') frame = command.frames[path];
					}
					if (role) next = add(parent, { role, name: label, focusable, frame }, element);
				}
				if (foreignBoundaries.has(name) || name === 'select') continue;
				const children = childrenOf(element);
				for (let index = children.length - 1; index >= 0; index -= 1) pending.push([children[index], next]);
			}
			if (version !== state.version) return { f: 'staleTarget' };

			const snapshotID = hex(16);
			state.scopes.set(command.scope, {
				snapshotID, version, references, expires: Date.now() + referenceLifetime,
			});
			while (state.scopes.size > 4) state.scopes.delete(state.scopes.keys().next().value);
			const omissions = [
				'subframes', 'crossOriginFrames', 'fencedFrames', 'canvasPixels', 'generatedText', 'computedNames',
				'formValues', 'passwordSubtrees',
			].filter((omission) => !(command.formValues && omission === 'formValues'));
			return {
				snapshot: {
					snapshotID,
					documentID: state.documentID,
					frameID: state.frameID,
					domVersion: String(version),
					nodes,
					omissions,
					windowStart: start,
					totalNodes: projected,
				},
			};
		};

		const resolve = (command) => {
			const scope = state.scopes.get(command.scope);
			if (!scope || scope.snapshotID !== command.snapshotID || Date.now() > scope.expires
				|| scope.version !== state.version) return { f: 'staleReference' };
			if (command.reference === command.snapshotID) return { scope, element: null };
			const reference = scope.references.get(command.reference);
			const element = reference && reference.deref();
			if (!element || !element.isConnected || element.ownerDocument !== document) return { f: 'staleReference' };
			if (inPassword(element)) return { f: 'notInteractable' };
			return { scope, element };
		};
		const isShown = (element) => {
			const box = element.getBoundingClientRect();
			if (box.width <= 0 && box.height <= 0) return false;
			for (let current = element; current && current.nodeType === 1; current = composedParent(current)) {
				const style = getComputedStyle(current);
				if (style.visibility === 'hidden' || style.display === 'none' || Number(style.opacity) === 0) return false;
			}
			return true;
		};
		const isDisabled = (element) => (element.matches && element.matches(':disabled')) || !!element.closest('[inert]');
		const center = (element) => {
			const box = element.getBoundingClientRect();
			return { x: box.left + box.width / 2, y: box.top + box.height / 2 };
		};
		const modifierFlags = (modifiers) => ({
			shiftKey: modifiers.includes('shift'),
			ctrlKey: modifiers.includes('control'),
			altKey: modifiers.includes('option'),
			metaKey: modifiers.includes('command'),
		});
		const pointer = (target, type, point, flags, detail) => {
			const init = {
				bubbles: true, cancelable: true, composed: true, view: window,
				clientX: point.x, clientY: point.y, button: 0, detail: detail || 0, ...flags,
			};
			if (type.startsWith('pointer')) {
				return target.dispatchEvent(new PointerEvent(type, {
					...init, pointerId: 1, pointerType: 'mouse', isPrimary: true,
					buttons: type === 'pointerdown' ? 1 : 0,
				}));
			}
			return target.dispatchEvent(new MouseEvent(type, { ...init, buttons: type === 'mousedown' ? 1 : 0 }));
		};
		const hover = (target, point, flags) => {
			for (const type of ['pointerover', 'pointerenter', 'mouseover', 'mouseenter', 'pointermove', 'mousemove']) {
				pointer(target, type, point, flags, 0);
			}
		};
		const press = (target, point, flags, count) => {
			for (let click = 1; click <= count; click += 1) {
				const down = pointer(target, 'pointerdown', point, flags, click) && pointer(target, 'mousedown', point, flags, click);
				if (down && target.focus && isFocusable(target) && document.activeElement !== target) {
					target.focus({ preventScroll: true });
				}
				pointer(target, 'pointerup', point, flags, click);
				pointer(target, 'mouseup', point, flags, click);
				pointer(target, 'click', point, flags, click);
				if (click === 2) pointer(target, 'dblclick', point, flags, click);
			}
		};
		const nativeValueSetter = (element) => {
			const prototype = tag(element) === 'textarea' ? HTMLTextAreaElement.prototype
				: tag(element) === 'select' ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
			return Object.getOwnPropertyDescriptor(prototype, 'value').set;
		};
		const fire = (element, type, init) => element.dispatchEvent(type === 'input'
			? new InputEvent('input', { bubbles: true, composed: true, ...init })
			: new Event(type, { bubbles: true }));
		const key = (target, type, value, flags) => target.dispatchEvent(new KeyboardEvent(type, {
			key: value,
			code: value.length === 1 ? '' : value,
			bubbles: true, cancelable: true, composed: true, view: window, ...flags,
		}));
		const isEditable = (element) => isTextField(element) || element.isContentEditable;
		const focus = (element) => {
			if (document.activeElement !== element && element.focus) element.focus({ preventScroll: true });
		};
		const caretToEnd = (element) => {
			if (isTextField(element)) {
				try { element.setSelectionRange(element.value.length, element.value.length); } catch (error) {}
				return;
			}
			const range = document.createRange();
			range.selectNodeContents(element);
			range.collapse(false);
			const selection = getSelection();
			selection.removeAllRanges();
			selection.addRange(range);
		};
		const insert = (element, text) => {
			if (document.execCommand('insertText', false, text)) return;
			if (!isTextField(element)) return;
			const startOffset = element.selectionStart ?? element.value.length;
			const endOffset = element.selectionEnd ?? element.value.length;
			nativeValueSetter(element).call(
				element,
				element.value.slice(0, startOffset) + text + element.value.slice(endOffset)
			);
			fire(element, 'input', { inputType: 'insertText', data: text });
		};
		const editingKeys = new Set(['Backspace', 'Delete', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End', 'Enter']);
		const performKey = (element, value, flags) => {
			if (!key(element, 'keydown', value, flags)) { key(element, 'keyup', value, flags); return; }
			const printable = value.length <= 2 && [...value].length === 1;
			if (printable) key(element, 'keypress', value, flags);
			if (isEditable(element) && !flags.ctrlKey && !flags.altKey && !flags.metaKey) {
				if (printable) {
					insert(element, value);
				} else if (value === 'Backspace') {
					document.execCommand('delete');
				} else if (value === 'Delete') {
					document.execCommand('forwardDelete');
				} else if (value === 'Enter') {
					if (tag(element) === 'textarea' || element.isContentEditable) {
						document.execCommand('insertLineBreak');
					} else if (element.form) {
						element.form.requestSubmit();
					}
				} else if (value.startsWith('Arrow') || value === 'Home' || value === 'End') {
					const selection = getSelection();
					const direction = value === 'ArrowLeft' || value === 'ArrowUp' || value === 'Home' ? 'backward' : 'forward';
					const granularity = value === 'Home' || value === 'End' ? 'lineboundary'
						: value === 'ArrowUp' || value === 'ArrowDown' ? 'line' : 'character';
					selection.modify(flags.shiftKey ? 'extend' : 'move', direction, granularity);
				}
			} else if ((value === 'Enter' || value === ' ') && !flags.ctrlKey && !flags.altKey && !flags.metaKey) {
				element.click();
			} else if (value === 'Tab' && !flags.ctrlKey && !flags.altKey && !flags.metaKey) {
				const order = Array.from(document.querySelectorAll('*')).filter((candidate) => isFocusable(candidate)
					&& candidate.tabIndex >= 0 && !isDisabled(candidate) && isShown(candidate));
				const index = order.indexOf(element);
				const next = order[(index + (flags.shiftKey ? -1 : 1) + order.length) % order.length];
				if (next) next.focus();
			}
			key(element, 'keyup', value, flags);
		};

		const at = (point) => {
			const target = document.elementFromPoint(point.x, point.y);
			return target && target.ownerDocument === document && !inPassword(target) ? target : null;
		};
		const move = (target, point, flags) => {
			const init = {
				bubbles: true, cancelable: true, composed: true, view: window,
				clientX: point.x, clientY: point.y, button: 0, buttons: 1, ...flags,
			};
			target.dispatchEvent(new PointerEvent('pointermove', { ...init, pointerId: 1, pointerType: 'mouse', isPrimary: true }));
			target.dispatchEvent(new MouseEvent('mousemove', init));
		};
		const dragEvent = (target, type, point, transfer, flags) => target.dispatchEvent(new DragEvent(type, {
			bubbles: true, cancelable: !['dragleave', 'dragend'].includes(type), composed: true, view: window,
			clientX: point.x, clientY: point.y, button: 0, buttons: type === 'dragend' ? 0 : 1,
			dataTransfer: transfer, ...flags,
		}));

		// A press, moves in `steps` and a release from the source to the destination. A draggable
		// source (an element with draggable, a link or an image) gets HTML drag and drop's events
		// with one data transfer, as a real drag would, and its pointer is cancelled; anything else
		// gets the mouse and pointer moves a script-driven drag follows.
		const drag = (command, element, scope, zoom, flags) => {
			let source = element;
			let from = null;
			if (command.point) {
				from = { x: command.point.x / zoom, y: command.point.y / zoom };
				source = at(from);
			} else if (element && isShown(element)) {
				from = center(element);
			}
			if (!source || !from) return refuse('notInteractable');
			let to = null;
			if (command.destinationReference) {
				const reference = scope && scope.references.get(command.destinationReference);
				const destination = reference && reference.deref();
				if (!destination || !destination.isConnected || destination.ownerDocument !== document) {
					return refuse('staleReference');
				}
				if (inPassword(destination) || !isShown(destination)) return refuse('notInteractable');
				to = center(destination);
			} else if (command.destinationPoint) {
				to = { x: command.destinationPoint.x / zoom, y: command.destinationPoint.y / zoom };
			} else {
				return refuse('invalidValue');
			}
			const steps = Math.min(Math.max(command.steps || 1, 1), 32);
			hover(source, from, flags);
			const pressed = pointer(source, 'pointerdown', from, flags, 1) && pointer(source, 'mousedown', from, flags, 1);
			const draggable = source.closest && source.closest('[draggable="true"], a[href], img');
			let transfer = null;
			if (pressed && draggable && draggable.getAttribute('draggable') !== 'false') {
				transfer = new DataTransfer();
				if (draggable.href) transfer.setData('text/uri-list', draggable.href);
				if (dragEvent(draggable, 'dragstart', from, transfer, flags)) {
					pointer(source, 'pointercancel', from, flags, 0);
				} else {
					transfer = null;
				}
			}
			let over = null;
			let accepts = false;
			let last = source;
			for (let step = 1; step <= steps; step += 1) {
				const point = { x: from.x + (to.x - from.x) * step / steps, y: from.y + (to.y - from.y) * step / steps };
				const target = at(point) || document.documentElement;
				if (transfer) {
					dragEvent(draggable, 'drag', point, transfer, flags);
					if (target !== over) {
						dragEvent(target, 'dragenter', point, transfer, flags);
						if (over) dragEvent(over, 'dragleave', point, transfer, flags);
						over = target;
					}
					accepts = !dragEvent(target, 'dragover', point, transfer, flags);
				} else {
					move(target, point, flags);
				}
				last = target;
			}
			if (transfer) {
				if (accepts) {
					dragEvent(last, 'drop', to, transfer, flags);
				} else if (over) {
					dragEvent(over, 'dragleave', to, transfer, flags);
				}
				dragEvent(draggable, 'dragend', to, transfer, flags);
				return { d: 'dispatched' };
			}
			pointer(last, 'pointerup', to, flags, 1);
			pointer(last, 'mouseup', to, flags, 1);
			return { d: 'dispatched' };
		};

		const act = (command) => {
			const resolved = resolve(command);
			if (resolved.f) return { d: 'notDispatched', f: resolved.f };
			const keeps = command.kind === 'hover';
			if (!keeps) state.scopes.delete(command.scope);
			const outcome = perform(command, resolved.element, resolved.scope);
			if (keeps && outcome.d !== 'dispatched') state.scopes.delete(command.scope);
			return outcome;
		};
		const refuse = (failure) => ({ d: 'notDispatched', f: failure });
		const perform = (command, element, scope) => {
			const zoom = command.zoom > 0 ? command.zoom : 1;
			const flags = modifierFlags(command.modifiers || []);
			if (command.kind === 'drag') return drag(command, element, scope, zoom, flags);
			if (command.kind === 'hover' || command.kind === 'pointerClick') {
				let target = element;
				let point;
				if (command.point) {
					point = { x: command.point.x / zoom, y: command.point.y / zoom };
					target = document.elementFromPoint(point.x, point.y);
					if (!target || target.ownerDocument !== document) return refuse('notInteractable');
					if (inPassword(target)) return refuse('notInteractable');
				} else {
					if (!element || !isShown(element)) return refuse('notInteractable');
					point = center(element);
				}
				const fileOrSelect = tag(target) === 'select' || (tag(target) === 'input'
					&& ['file', 'color'].includes(String(target.type).toLowerCase()));
				if (fileOrSelect) return refuse('notInteractable');
				hover(target, point, command.kind === 'hover' ? {} : flags);
				if (command.kind === 'pointerClick') press(target, point, flags, command.clickCount || 1);
				return { d: 'dispatched' };
			}
			if (!element) return refuse('invalidValue');
			switch (command.kind) {
			case 'click': {
				if (isDisabled(element) || !isShown(element)) return refuse('notInteractable');
				if (tag(element) === 'input' && String(element.type).toLowerCase() === 'file') return refuse('notInteractable');
				const point = center(element);
				const down = pointer(element, 'pointerdown', point, {}, 1) && pointer(element, 'mousedown', point, {}, 1);
				if (down && isFocusable(element)) focus(element);
				pointer(element, 'pointerup', point, {}, 1);
				pointer(element, 'mouseup', point, {}, 1);
				element.click();
				return { d: 'dispatched' };
			}
			case 'replaceText': {
				if (!isTextField(element)) return refuse('unsupportedControl');
				if (isDisabled(element) || element.readOnly) return refuse('notInteractable');
				if (tag(element) === 'input' && /[\r\n]/.test(command.value)) return refuse('invalidValue');
				if (/\r/.test(command.value)) return refuse('invalidValue');
				if (element.maxLength >= 0 && command.value.length > element.maxLength) return refuse('invalidValue');
				if (element.value === command.value) return { d: 'unchanged' };
				nativeValueSetter(element).call(element, command.value);
				fire(element, 'input', { inputType: 'insertReplacementText', data: command.value });
				fire(element, 'change');
				return { d: 'dispatched' };
			}
			case 'selectValue':
			case 'selectValues': {
				if (tag(element) !== 'select') return refuse('unsupportedControl');
				const multiple = command.kind === 'selectValues';
				if (element.multiple !== multiple) return refuse('unsupportedControl');
				if (isDisabled(element)) return refuse('notInteractable');
				const wanted = multiple ? command.values : [command.value];
				const options = Array.from(element.options);
				const chosen = [];
				for (const value of wanted) {
					const matches = options.filter((option) => option.value === value);
					if (matches.length === 0) return refuse('optionNotFound');
					if (matches.length > 1) return refuse('ambiguousOption');
					const option = matches[0];
					const hidden = option.hidden || getComputedStyle(option).display === 'none';
					if (option.disabled || (option.parentElement && option.parentElement.disabled) || hidden) {
						return refuse('notInteractable');
					}
					chosen.push(option);
				}
				const same = options.every((option) => option.selected === chosen.includes(option));
				if (same) return { d: 'unchanged' };
				for (const option of options) option.selected = chosen.includes(option);
				fire(element, 'input');
				fire(element, 'change');
				return { d: 'dispatched' };
			}
			case 'setChecked': {
				const type = tag(element) === 'input' ? String(element.type).toLowerCase() : '';
				if (type !== 'checkbox' && type !== 'radio') return refuse('unsupportedControl');
				if (isDisabled(element) || !isShown(element)) return refuse('notInteractable');
				if (type === 'radio' && !command.checked) return refuse('invalidValue');
				if (element.checked === command.checked) return { d: 'unchanged' };
				element.checked = command.checked;
				fire(element, 'input');
				fire(element, 'change');
				return { d: 'dispatched' };
			}
			case 'typeText': {
				if (!isEditable(element)) return refuse('unsupportedControl');
				if (isDisabled(element) || element.readOnly) return refuse('notInteractable');
				if (tag(element) === 'input' && command.value.includes('\n')) return refuse('invalidValue');
				focus(element);
				caretToEnd(element);
				for (const character of command.value) {
					if (character === '\n') {
						if (key(element, 'keydown', 'Enter', {})) document.execCommand('insertLineBreak');
						key(element, 'keyup', 'Enter', {});
						continue;
					}
					if (key(element, 'keydown', character, {}) && key(element, 'keypress', character, {})) {
						insert(element, character);
					}
					key(element, 'keyup', character, {});
				}
				return { d: 'dispatched' };
			}
			case 'keyPress':
			case 'keyChord': {
				if (isDisabled(element)) return refuse('notInteractable');
				focus(element);
				performKey(element, command.value, command.kind === 'keyChord' ? flags : {});
				return { d: 'dispatched' };
			}
			case 'upload': {
				if (tag(element) !== 'input' || String(element.type).toLowerCase() !== 'file') {
					return refuse('unsupportedControl');
				}
				if (isDisabled(element)) return refuse('notInteractable');
				if (command.values.length > 1 && !element.multiple) return refuse('invalidValue');
				if (command.opens) element.click();
				return { d: 'dispatched' };
			}
			case 'scroll': {
				const vertical = command.axis === 'vertical';
				let target = null;
				for (let current = element, depth = 0; current && depth < 512; current = composedParent(current), depth += 1) {
					if (current.nodeType !== 1) continue;
					const scrolling = current === document.scrollingElement || current === document.documentElement;
					const overflow = getComputedStyle(current)[vertical ? 'overflowY' : 'overflowX'];
					const extent = vertical ? current.scrollHeight - current.clientHeight : current.scrollWidth - current.clientWidth;
					if (extent > 0 && (scrolling || ['auto', 'scroll', 'overlay'].includes(overflow))) { target = current; break; }
				}
				if (!target) {
					const page = document.scrollingElement;
					const extent = page && (vertical ? page.scrollHeight - page.clientHeight : page.scrollWidth - page.clientWidth);
					if (!page || extent <= 0) return refuse('noScrollableContainer');
					target = page;
				}
				const property = vertical ? 'scrollTop' : 'scrollLeft';
				const extent = vertical ? target.scrollHeight - target.clientHeight : target.scrollWidth - target.clientWidth;
				const negative = !vertical && getComputedStyle(target).direction === 'rtl';
				const lower = negative ? -extent : 0;
				const upper = negative ? 0 : extent;
				const before = target[property];
				const after = Math.min(upper, Math.max(lower, before + command.delta));
				if (Math.abs(after - before) < 0.5) return { d: 'unchanged' };
				target.scrollTo({ [vertical ? 'top' : 'left']: after, behavior: 'instant' });
				return { d: 'dispatched' };
			}
			default:
				return refuse('unsupported');
			}
		};

		return {
			run(command) {
				try {
					if (command.action === 'frame') return { id: state.frameID, path: framePath() };
					return command.action === 'inspect' ? inspect(command) : act(command);
				} catch (error) {
					if (error instanceof RangeError && error.message === 'limit') return { f: 'limitExceeded' };
					return command.action === 'inspect' ? { f: 'engineFailed' } : { d: 'possiblyDispatched', f: 'engineFailed' };
				}
			},
		};
	})();
	"""#

	/// The library, then `command` run by it, as a script body for `WebKitPage.evaluate`.
	internal static func script(_ command: String) -> String {
		"\(library)\nreturn globalThis.__arxAutomation.run(\(command));"
	}
}
