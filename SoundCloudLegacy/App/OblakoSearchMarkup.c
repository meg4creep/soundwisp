// SPDX-License-Identifier: GPL-3.0-only
#include "OblakoSearchMarkup.h"
#include <limits.h>
#include <stdio.h>
#include <libxml/HTMLparser.h>
#include <libxml/xpath.h>

static xmlChar *FirstValue(xmlXPathContextPtr xpath, xmlNodePtr cell, const char *expression)
{
    xmlXPathObjectPtr result = xmlXPathNodeEval(cell, BAD_CAST expression, xpath);
    xmlNodeSetPtr hits = result ? result->nodesetval : NULL;
    xmlChar *value = hits && hits->nodeNr ? xmlNodeGetContent(hits->nodeTab[0]) : NULL;
    if (result)
        xmlXPathFreeObject(result);
    return value;
}

static int ReadMarkup(const char *html, size_t length, const char *scope, const char *emptyScope,
                      OblakoSearchLink link, void *context)
{
    if (!html || !length || length > INT_MAX || !link)
        return -1;

    htmlDocPtr document = htmlReadMemory(html, (int)length, NULL, "UTF-8",
        HTML_PARSE_NONET | HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING | HTML_PARSE_COMPACT);
    if (!document)
        return -1;

    xmlXPathContextPtr xpath = xmlXPathNewContext(document);
    int inspected = -1;
    if (xpath) {
        char expression[192];
        snprintf(expression, sizeof expression,
            "%s//a[@data-testid='cell-entity-link'][@href]", scope);
        xmlXPathObjectPtr cells = xmlXPathEvalExpression(BAD_CAST expression, xpath);
        xmlNodeSetPtr hits = cells ? cells->nodesetval : NULL;
        if (hits && hits->nodeNr > 0) {
            inspected = hits->nodeNr < 80 ? hits->nodeNr : 80;
            for (int i = 0; i < inspected; ++i) {
                xmlNodePtr cell = hits->nodeTab[i];
                xmlChar *address = xmlGetProp(cell, BAD_CAST "href");
                xmlChar *title = xmlGetProp(cell, BAD_CAST "aria-label");
                if (address && title) {
                    xmlChar *subtitle = FirstValue(xpath, cell,
                        ".//*[starts-with(@class,'Information_CellSubtitle__')]");
                    xmlChar *artwork = FirstValue(xpath, cell, ".//img[@data-testid='actual-image']/@src");
                    link(context, (const char *)address, (const char *)title,
                         (const char *)subtitle, (const char *)artwork);
                    xmlFree(subtitle);
                    xmlFree(artwork);
                }
                xmlFree(address);
                xmlFree(title);
            }
        } else {
            snprintf(expression, sizeof expression,
                "%s//*[starts-with(@class,'HeroMessage_Container__')]", emptyScope);
            xmlXPathObjectPtr empty = xmlXPathEvalExpression(BAD_CAST expression, xpath);
            if (empty && empty->nodesetval && empty->nodesetval->nodeNr > 0)
                inspected = 0;
            if (empty)
                xmlXPathFreeObject(empty);
        }
        if (cells)
            xmlXPathFreeObject(cells);
        xmlXPathFreeContext(xpath);
    }
    xmlFreeDoc(document);
    return inspected;
}

int OblakoReadSearchMarkup(const char *html, size_t length, OblakoSearchCategory category,
                           OblakoSearchLink link, void *context)
{
    static const char *panels[] = { NULL, "Tracks", "People", "Playlists" };
    if (category <= OblakoSearchAll || category >= OblakoSearchCategoryCount)
        return -1;
    char scope[80];
    snprintf(scope, sizeof scope, "//*[@id='search-results-tabs-panel-%s']", panels[category]);
    return ReadMarkup(html, length, scope, scope, link, context);
}

int OblakoReadCollectionMarkup(const char *html, size_t length, OblakoSearchLink link, void *context)
{
    return ReadMarkup(html, length, "(//main//ul[starts-with(@class,'List_VerticalList__')])[1]",
        "//main", link, context);
}
