'use strict';

class FakeText {
	constructor(data) {
		this.nodeType = 3;
		this.data = String(data);
		this.parentNode = null;
	}

	get textContent() {
		return this.data;
	}
}

class FakeElement {
	constructor(tag) {
		this.nodeType = 1;
		this.nodeName = String(tag);
		this.attributes = {};
		this.childNodes = [];
		this.style = {};
		this.listeners = {};
		this.disabled = false;
		this.className = '';
		this.value = '';
		this.markup = null;
		this.parentNode = null;
	}

	setAttribute(name, value) {
		const text = String(value);

		this.attributes[name] = text;

		if (name == 'class')
			this.className = text;

		if (name == 'value')
			this.value = text;

		if (name == 'style') {
			this.style = {};

			text.split(';').forEach((part) => {
				const at = part.indexOf(':');

				if (at > 0)
					this.style[part.substring(0, at).trim()] = part.substring(at + 1).trim();
			});
		}
	}

	getAttribute(name) {
		return Object.prototype.hasOwnProperty.call(this.attributes, name) ? this.attributes[name] : null;
	}

	addEventListener(type, fn) {
		if (!Object.prototype.hasOwnProperty.call(this.listeners, type))
			this.listeners[type] = [];

		this.listeners[type].push(fn);
	}

	appendChild(child) {
		if (child.parentNode)
			child.parentNode.removeChild(child);

		this.childNodes.push(child);
		child.parentNode = this;

		return child;
	}

	removeChild(child) {
		const at = this.childNodes.indexOf(child);

		if (at < 0)
			throw new Error('removeChild: the node is not a child of this element');

		this.childNodes.splice(at, 1);
		child.parentNode = null;

		return child;
	}

	get firstChild() {
		return this.childNodes.length ? this.childNodes[0] : null;
	}

	get lastChild() {
		return this.childNodes.length ? this.childNodes[this.childNodes.length - 1] : null;
	}

	set innerHTML(html) {
		this.childNodes.slice().forEach((c) => { this.removeChild(c); });
		this.markup = String(html);
	}

	get textContent() {
		return (this.markup === null ? '' : this.markup) +
			this.childNodes.map(function(c) { return c.textContent; }).join('');
	}

	click() {
		if (this.disabled)
			return false;

		(this.listeners.click || []).forEach((fn) => {
			fn({ target: this, preventDefault: function() {} });
		});

		return true;
	}

	change(nextValue) {
		this.value = String(nextValue);

		(this.listeners.change || []).forEach((fn) => {
			fn({ target: this, preventDefault: function() {} });
		});
	}
}

function makeDom() {
	const dom = {
		elem: function(e) {
			return (e != null && typeof e == 'object' && 'nodeType' in e);
		},

		append: function(node, children) {
			if (!dom.elem(node))
				return null;

			if (Array.isArray(children)) {
				for (let i = 0; i < children.length; i++)
					if (dom.elem(children[i]))
						node.appendChild(children[i]);
					else if (children[i] !== null && children[i] !== undefined)
						node.appendChild(new FakeText(`${children[i]}`));

				return node.lastChild;
			}
			else if (typeof children === 'function') {
				return dom.append(node, children(node));
			}
			else if (dom.elem(children)) {
				return node.appendChild(children);
			}
			else if (children !== null && children !== undefined) {
				node.innerHTML = `${children}`;
				return node.lastChild;
			}

			return null;
		},

		content: function(node, children) {
			if (!dom.elem(node))
				return null;

			while (node.firstChild)
				node.removeChild(node.firstChild);

			node.markup = null;

			return dom.append(node, children);
		},

		attr: function(node, key, val) {
			let attr = null;

			if (!dom.elem(node))
				return null;

			if (typeof key === 'object' && key !== null)
				attr = key;
			else if (typeof key === 'string')
				attr = {}, attr[key] = val;

			for (key in attr) {
				if (!Object.prototype.hasOwnProperty.call(attr, key) || attr[key] == null)
					continue;

				switch (typeof attr[key]) {
				case 'function':
					node.addEventListener(key, attr[key]);
					break;

				case 'object':
					node.setAttribute(key, JSON.stringify(attr[key]));
					break;

				default:
					node.setAttribute(key, attr[key]);
				}
			}
		},

		create: function(html, attr, data) {
			let elem;

			if (!(attr instanceof Object) || Array.isArray(attr))
				data = attr, attr = null;

			if (dom.elem(html))
				elem = html;
			else if (typeof html != 'string' || html.charCodeAt(0) === 60)
				throw new Error('this stage has no parser for markup');
			else
				elem = new FakeElement(html);

			dom.attr(elem, attr);
			dom.append(elem, data);

			return elem;
		}
	};

	return dom;
}

function findAll(node, test) {
	const out = [];

	if (node.nodeType != 1)
		return out;

	if (test(node))
		out.push(node);

	node.childNodes.forEach(function(c) {
		findAll(c, test).forEach(function(n) { out.push(n); });
	});

	return out;
}

function byTag(node, tag) {
	return findAll(node, function(n) { return n.nodeName == tag; });
}

function withMarkup(node) {
	return findAll(node, function(n) { return n.markup !== null; });
}

function shown(node) {
	let n = node;

	while (n) {
		if (n.style.display == 'none')
			return false;

		n = n.parentNode;
	}

	return true;
}

function visibleText(node) {
	if (node.nodeType != 1)
		return node.data;

	if (node.style.display == 'none')
		return '';

	return (node.markup === null ? '' : node.markup) +
		node.childNodes.map(visibleText).join('');
}

module.exports = {
	FakeElement: FakeElement,
	FakeText: FakeText,
	makeDom: makeDom,
	findAll: findAll,
	byTag: byTag,
	withMarkup: withMarkup,
	shown: shown,
	visibleText: visibleText
};
