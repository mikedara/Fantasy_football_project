{# Deletes the temporary datasets one pull request built. Refuses anything else. #}
{% macro drop_ci_datasets() %}
    {% if target.name != 'ci' or not modules.re.fullmatch('ci_pr_[0-9]+', target.schema) %}
        {{ exceptions.raise_compiler_error('drop_ci_datasets only runs on the ci target') }}
    {% endif %}
    {% if execute %}
        {% set schemas = [target.schema] %}
        {% for node in graph.nodes.values() %}
            {% if node.schema.startswith(target.schema ~ '_') and node.schema not in schemas %}
                {% do schemas.append(node.schema) %}
            {% endif %}
        {% endfor %}
        {% for schema in schemas %}
            {% do log('Dropping ' ~ schema, info=true) %}
            {% do drop_schema(api.Relation.create(database=target.database, schema=schema)) %}
        {% endfor %}
    {% endif %}
{% endmacro %}
